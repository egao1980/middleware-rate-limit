;;;; Limits and refusals decided on policy-protocol.

(in-package #:middleware-rate-limit/tests)

(defun %user-request (user &rest args)
  (apply #'%request :properties (list :user user) args))

(deftest limits-per-user-from-a-policy
  ;; No default limit: the policy layer gives each kind of caller its own.
  (let* ((*now* 0)
         (h (%handler :rate-limit nil
                      :rate-limit-policy
                      (pol:make-policy
                       :name "plans"
                       :rules '((permit :id "free" :action "limit" :when (user "ann")
                                 :obligation (limit 1 60))
                                (permit :id "pro" :action "limit" :when (user "bob")
                                 :obligation (limit 3 60)))))))
    (ok (equal '(200 429)
               (loop repeat 2 collect (first (handle h (%user-request "ann"))))))
    (ok (equal '(200 200 200 429)
               (loop repeat 4 collect (first (handle h (%user-request "bob" :addr "10.0.0.2"))))))
    (ok (= 200 (first (handle h (%user-request "cy" :addr "10.0.0.3"))))
        "no limit applies: not counted")))

(deftest inner-layer-adds-a-tighter-limit
  ;; The default 10/min plus a route rule 2/s for /login: both are enforced.
  (let* ((*now* 0)
         (h (%handler :rate-limit '(10 60)
                      :rate-limit-policy
                      (pol:make-policy
                       :rules '((permit :id "login" :action "limit" :resource "/login"
                                 :obligation (limit 2 1)))))))
    (ok (equal '(200 200 429) (loop repeat 3 collect (%status h :path "/login"))))
    (ok (= 200 (%status h :path "/home")) "/home: only the default limit")))

(deftest multiple-limits-headers-name-the-tightest
  (let* ((*now* 0)
         (h (%handler :rate-limit '(10 60)
                      :rate-limit-policy
                      (pol:make-policy :rules '((permit :action "limit"
                                                 :obligation (limit 2 1)))))))
    (let ((r (handle h (%request))))
      (ok (equal "2" (%header r :ratelimit-limit)))
      (ok (equal "1" (%header r :ratelimit-remaining)))
      (ok (equal "10;w=60, 2;w=1" (%header r :ratelimit-policy)) "outer layer first"))))

(deftest inner-forbid-refuses
  (let* ((*now* 0)
         (h (%handler :rate-limit '(10 60)
                      :rate-limit-policy
                      (pol:make-policy
                       :rules '((forbid :id "banned" :action "request" :when (user "eve")
                                 :feedback "This user is blocked."))))))
    (let ((r (handle h (%user-request "eve"))))
      (ok (= 429 (first r)))
      (ok (null (%header r :retry-after)) "no limit was exceeded: no Retry-After"))
    (ok (= 200 (first (handle h (%user-request "ann" :addr "10.0.0.2")))))))

(deftest decision-and-explanation
  (let* ((*now* 0)
         (h (%handler :rate-limit '(1 60))))
    (let ((d (check-rate-limit h (%request))))
      (ok (rate-limit-decision-allowed-p d))
      (ok (eq :permit (pol:decision-effect (rate-limit-decision-request-decision d))))
      (ok (= 1 (length (rate-limit-decision-buckets d))))
      (let ((b (first (rate-limit-decision-buckets d))))
        (ok (= 1 (bucket-limit b)))
        (ok (= 60 (bucket-period b)))
        (ok (bucket-allowed-p b))
        (ok (= 0 (bucket-remaining b)))))
    (let* ((d (check-rate-limit h (%request)))
           (text (explain-rate-limit d)))
      (ng (rate-limit-decision-allowed-p d))
      (ok (equal "rate-limit-exceeded"
                 (pol:policy-rule-id (pol:decision-rule (rate-limit-decision-request-decision d)))))
      (ok (search "Rate limit refused" text))
      (ok (search "10.0.0.1" text))
      (ok (search "rate-limit-exceeded" text))
      (ok (search "1 per 60 s" text)))))

(deftest policy-by-name
  (pol:defpolicy rate-limit-test-plan ()
    (permit :id "all" :action "limit" :obligation (limit 1 60)))
  (let* ((*now* 0)
         (h (%handler :rate-limit-policy 'rate-limit-test-plan)))
    (ok (equal '(200 429) (loop repeat 2 collect (%status h))))))

(deftest context-facts
  ;; method, route, client and user facts reach the policy.
  (let* ((*now* 0)
         (h (%handler :rate-limit-policy
                      (pol:make-policy
                       :rules '((permit :action "limit"
                                 :when (and (method "post") (route "/orders")
                                        (client "10.0.0.1"))
                                 :obligation (limit 1 60)))))))
    (flet ((post ()
             (first (handle h (%request :method :post :path "/orders/7"
                                        :properties '(:route "/orders"))))))
      (ok (equal '(200 429) (list (post) (post))))
      (ok (= 200 (%status h :method :get :path "/orders/7"))))))
