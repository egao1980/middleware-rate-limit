;;;; Token buckets (GCRA) on the virtual clock: burst, refill, keys, shared store.

(in-package #:middleware-rate-limit/tests)

(deftest burst-then-refuse
  (let ((*now* 1000) (*app-calls* 0)
        (h (%handler :rate-limit '(3 60))))
    (ok (equal '(200 200 200 429) (loop repeat 4 collect (%status h))))
    (ok (= 3 *app-calls*) "the app does not run for a refused request")))

(deftest refill-one-token-per-interval
  (let ((*now* 1000)
        (h (%handler :rate-limit '(3 60))))
    (loop repeat 3 do (%status h))
    (ok (= 429 (%status h)))
    (setf *now* 1019)
    (ok (= 429 (%status h)) "19 s: no token yet (one per 20 s)")
    (setf *now* 1020)
    (ok (= 200 (%status h)) "20 s: one token")
    (ok (= 429 (%status h)))
    (setf *now* 1100)
    (ok (equal '(200 200 200 429) (loop repeat 4 collect (%status h)))
        "after a full period the whole burst is back, never more")))

(deftest two-keys
  (let ((*now* 0)
        (h (%handler :rate-limit '(2 10))))
    (ok (equal '(200 200 429) (loop repeat 3 collect (%status h :addr "10.0.0.1"))))
    (ok (equal '(200 200 429) (loop repeat 3 collect (%status h :addr "10.0.0.2"))))))

(deftest key-function
  (let ((*now* 0)
        (h (%handler :rate-limit '(1 10)
                     :rate-limit-key (lambda (request)
                                       (or (request-property request :user) "anon")))))
    (ok (= 200 (%status h :addr "1.1.1.1" :properties '(:user "ann"))))
    (ok (= 429 (%status h :addr "2.2.2.2" :properties '(:user "ann"))) "same user, other address")
    (ok (= 200 (%status h :addr "1.1.1.1" :properties '(:user "bob"))))))

(deftest store-shared-by-two-instances
  (let* ((*now* 0)
         (store (cache:make-in-memory-ttl-cache))
         (a (make-handler '(rate-limit-handler clack-handler)
                          :app #'%app :rate-limit '(3 60) :rate-limit-clock #'%clock
                          :rate-limit-store store))
         (b (make-handler '(rate-limit-handler clack-handler)
                          :app #'%app :rate-limit '(3 60) :rate-limit-clock #'%clock
                          :rate-limit-store store)))
    (ok (equal '(200 200 200 429 429)
               (list (%status a) (%status b) (%status a) (%status b) (%status a))))))

(deftest state-in-store-has-a-ttl
  ;; Every write sets a TTL: the entry is gone once the bucket is full again.
  (let* ((*now* 0)
         (clock-now 0)
         (store (cache:make-in-memory-ttl-cache :clock (lambda () clock-now)))
         (h (make-handler '(rate-limit-handler clack-handler)
                          :app #'%app :rate-limit '(2 10) :rate-limit-clock #'%clock
                          :rate-limit-store store :rate-limit-prefix "rl:")))
    (%status h)
    (let ((key "rl:10.0.0.1:2/10"))
      (ok (cache:cache-get store key) "state stored under prefix, key and limit")
      (setf clock-now 5)
      (ok (null (cache:cache-get store key)) "gone after 5 s (one token's interval)"))))

(deftest string-state-from-a-wire-store
  ;; A store that keeps text (Redis) gives the state back as a string.
  (let* ((*now* 0)
         (store (cache:make-in-memory-ttl-cache))
         (h (make-handler '(rate-limit-handler clack-handler)
                          :app #'%app :rate-limit '(2 10) :rate-limit-clock #'%clock
                          :rate-limit-store store :rate-limit-prefix "rl:")))
    ;; TAT 15 s, in 1/2 µs ticks: the next token comes at t = 10.
    (cache:cache-put store "rl:10.0.0.1:2/10" "30000000")
    (ok (= 429 (%status h)))
    (setf *now* 10)
    (ok (= 200 (%status h)))))

(deftest bad-state-signals
  (let* ((*now* 0)
         (store (cache:make-in-memory-ttl-cache))
         (h (make-handler '(rate-limit-handler clack-handler)
                          :app #'%app :rate-limit '(2 10) :rate-limit-clock #'%clock
                          :rate-limit-store store :rate-limit-prefix "rl:")))
    (cache:cache-put store "rl:10.0.0.1:2/10" "garbage")
    (ok (signals (%status h) 'rate-limit-state-error))
    (ok (= 200 (handler-bind ((rate-limit-state-error #'continue))
                 (%status h)))
        "CONTINUE: start from a full bucket")))

(deftest fractional-period
  (let ((*now* 0)
        (h (%handler :rate-limit '(2 1))))
    (ok (equal '(200 200 429) (loop repeat 3 collect (%status h))))
    (setf *now* 1/2)
    (ok (= 200 (%status h)))))

(deftest option-checks
  (ok (signals (make-instance 'rate-limit-handler :rate-limit '(0 10)) 'type-error))
  (ok (signals (make-instance 'rate-limit-handler :rate-limit '(5 -1)) 'type-error))
  (ok (signals (make-instance 'rate-limit-handler :rate-limit 5) 'type-error))
  (ok (make-instance 'rate-limit-handler :rate-limit nil)))

;;; middleware-rate-limit#2: SECONDS / N not a whole number of µs. The TAT
;;; was rounded up on every write, so a burst at one clock reading got N-1.

(deftest-parametrize burst-admits-exactly-n
    ((n seconds now)
     (3 2 1000)
     (7 3 1000)
     (9 1 1000)
     (3 1 0)
     (6 7 1000)
     (3000 1 1000)
     (7 1 1000.1234567d0))
  ;; The store's TTLs run on the virtual clock too: at (3000 1) the first
  ;; entries live 1/3000 s, less than a slow machine takes per request.
  (let* ((*now* now)
         (h (%handler :rate-limit (list n seconds)
                      :rate-limit-store (cache:make-in-memory-ttl-cache :clock #'%clock))))
    (ok (every (lambda (s) (= s 200)) (loop repeat n collect (%status h)))
        (format nil "(~D ~D): all ~D admitted" n seconds n))
    (ok (= 429 (%status h)) (format nil "(~D ~D): request ~D refused" n seconds (1+ n)))))

(deftest odd-ratio-refills-on-the-exact-interval
  ;; (3 2): one token every 2/3 s, on the dot.
  (let ((*now* 1000)
        (h (%handler :rate-limit '(3 2))))
    (ok (equal '(200 200 200 429) (loop repeat 4 collect (%status h))))
    (setf *now* (+ 1000 2/3))
    (ok (equal '(200 429) (loop repeat 2 collect (%status h))) "one token at 2/3 s")
    (setf *now* (+ 1000 4/3))
    (ok (equal '(200 429) (loop repeat 2 collect (%status h))) "one more at 4/3 s")
    (setf *now* 1100)
    (ok (equal '(200 200 200 429) (loop repeat 4 collect (%status h)))
        "a full period later: N again, never more")))
