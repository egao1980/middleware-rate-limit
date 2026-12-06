;;;; HTTP: 429, Retry-After, RateLimit-* headers, pass-through.

(in-package #:middleware-rate-limit/tests)

(deftest refusal-response
  (let ((*now* 0)
        (h (%handler :rate-limit '(2 60))))
    (handle h (%request))
    (handle h (%request))
    (let ((r (handle h (%request))))
      (ok (= 429 (first r)))
      (ok (equal "30" (%header r :retry-after)) "one token every 30 s")
      (ok (equal "2" (%header r :ratelimit-limit)))
      (ok (equal "0" (%header r :ratelimit-remaining)))
      (ok (equal "60" (%header r :ratelimit-reset)))
      (ok (equal "2;w=60" (%header r :ratelimit-policy)))
      (ok (equal "text/plain; charset=utf-8" (%header r :content-type)))
      (ok (equal '("Too Many Requests") (third r))))))

(deftest allowed-response-headers
  (let ((*now* 0)
        (h (%handler :rate-limit '(3 60))))
    (let ((r (handle h (%request))))
      (ok (= 200 (first r)))
      (ok (equal "text/plain" (%header r :content-type)) "app headers kept")
      (ok (equal "3" (%header r :ratelimit-limit)))
      (ok (equal "2" (%header r :ratelimit-remaining)))
      (ok (equal "20" (%header r :ratelimit-reset)) "full again in 20 s")
      (ok (null (%header r :retry-after))))
    (let ((r (handle h (%request))))
      (ok (equal "1" (%header r :ratelimit-remaining)))
      (ok (equal "40" (%header r :ratelimit-reset))))))

(deftest headers-off
  (let ((*now* 0)
        (h (%handler :rate-limit '(1 60) :rate-limit-headers nil)))
    (let ((r (handle h (%request))))
      (ok (equal '(:content-type "text/plain") (second r))))
    (let ((r (handle h (%request))))
      (ok (= 429 (first r)))
      (ok (equal "60" (%header r :retry-after)) "Retry-After is always sent")
      (ok (null (%header r :ratelimit-limit))))))

(deftest streaming-response-gets-headers
  (let* ((*now* 0)
         (h (make-handler '(rate-limit-handler clack-handler)
                          :app (lambda (env)
                                 (declare (ignore env))
                                 (lambda (responder) (funcall responder '(200 nil ("x")))))
                          :rate-limit '(5 10) :rate-limit-clock #'%clock
                          :rate-limit-store (cache:make-in-memory-ttl-cache)))
         (response (handle h (%request)))
         (head nil))
    (ok (functionp response))
    (funcall response (lambda (list) (setf head list)))
    (ok (equal "4" (%header head :ratelimit-remaining)))))

(deftest no-limit-no-headers
  (let ((*now* 0)
        (h (%handler)))
    (let ((r (handle h (%request))))
      (ok (= 200 (first r)))
      (ok (null (%header r :ratelimit-limit))))))

(deftest rate-limited-signalled
  (let* ((*now* 0)
         (h (%handler :rate-limit '(1 60)))
         (seen nil))
    (handle h (%request))
    (handler-bind ((rate-limited (lambda (c) (setf seen (rate-limited-decision c)))))
      (handle h (%request)))
    (ok (typep seen 'rate-limit-decision))
    (ok (not (rate-limit-decision-allowed-p seen)))
    (ok (equal "10.0.0.1" (rate-limit-decision-key seen)))
    (ok (= 60 (rate-limit-decision-retry-after seen)))))

(deftest non-clack-passes-through
  (let ((h (make-handler '(rate-limit-handler function-handler)
                         :function (lambda (r) (list :echo r))
                         :rate-limit '(1 60)
                         :rate-limit-store (cache:make-in-memory-ttl-cache))))
    (ok (equal '(:echo 1) (handle h 1)))
    (ok (equal '(:echo 2) (handle h 2)))))

(deftest client-address-reader
  (ok (equal "10.0.0.9" (client-address (%request :addr "10.0.0.9"))))
  (ok (equal "unknown" (client-address (make-instance 'clack-request :env '(:path-info "/")))))
  (let ((r (%request :addr "10.0.0.9")))
    (setf (request-property r :client-address) "203.0.113.5")
    (ok (equal "203.0.113.5" (client-address r)) "a proxy layer's :client-address wins")))

(deftest default-store
  (let ((cache:*cache-backend* (cache:make-in-memory-ttl-cache)))
    (ok (eq cache:*cache-backend*
            (rate-limit-handler-store (make-instance 'rate-limit-handler)))))
  (let ((cache:*cache-backend* nil))
    (ok (typep (rate-limit-handler-store (make-instance 'rate-limit-handler))
               'cache:in-memory-ttl-cache))))
