;;;; middleware-rate-limit 0.1.1: RATE-LIMIT-HANDLER, request rate limits as
;;;; token buckets on cache-protocol, with the limits and the refusals decided
;;;; on policy-protocol (rule rules-and-logic; brief: cl-stack
;;;; docs/capabilities/middleware.md). The bucket arithmetic, header
;;;; formatting and option checks stay plain Lisp.
;;;;
;;;; RATE-LIMIT-HANDLER (a mixin, subclass of HANDLER)
;;;;
;;;;   Initargs, accessors, defaults:
;;;;     :RATE-LIMIT          RATE-LIMIT-HANDLER-LIMIT   NIL
;;;;         (N SECONDS), N and SECONDS positive integers: N requests per
;;;;         SECONDS for each key, in a burst of up to N. NIL: no default limit
;;;;         (limits come from the policy layer only).
;;;;     :RATE-LIMIT-KEY      RATE-LIMIT-HANDLER-KEY     #'CLIENT-ADDRESS
;;;;         A function of the request → the key (a string) a bucket is kept
;;;;         for: the client address, a user, an API key.
;;;;     :RATE-LIMIT-STORE    RATE-LIMIT-HANDLER-STORE (reader)
;;;;         A cache-protocol backend. Default: CACHE-PROTOCOL:*CACHE-BACKEND*
;;;;         at MAKE-INSTANCE, else a fresh in-memory TTL cache. Handlers in
;;;;         several processes that share a store (Redis) share the buckets.
;;;;     :RATE-LIMIT-POLICY   RATE-LIMIT-HANDLER-POLICY  NIL
;;;;         NIL, a POLICY-PROTOCOL:POLICY or LAYERED-POLICY, or a symbol naming
;;;;         one (DEFPOLICY): an INNER layer (THE POLICY below).
;;;;     :RATE-LIMIT-CLOCK    RATE-LIMIT-HANDLER-CLOCK
;;;;         A function of no arguments → seconds as a real. Default: Unix time
;;;;         from datetime-protocol (NOW): instances on several hosts that
;;;;         share a store must share the clock too.
;;;;     :RATE-LIMIT-PREFIX   RATE-LIMIT-HANDLER-PREFIX  "rate-limit:"
;;;;     :RATE-LIMIT-HEADERS  RATE-LIMIT-HANDLER-HEADERS T
;;;;         Send the RateLimit-* headers (below).
;;;;   A :RATE-LIMIT of the wrong shape signals a TYPE-ERROR at MAKE-INSTANCE
;;;;   (CHECK-TYPE, restart STORE-VALUE).
;;;;
;;;; CLIENT-ADDRESS request → string
;;;;   The request property :CLIENT-ADDRESS when a string (a trusted proxy
;;;;   layer sets it from X-Forwarded-For), else the env's :REMOTE-ADDR, else
;;;;   "unknown".
;;;;
;;;; THE POLICY (policy-protocol 0.4.1, on logic-protocol's default Datalog
;;;; backend, which loading logic-backend-datalog installs)
;;;;
;;;;   (RATE-LIMIT-POLICY handler request) → the policy the request is decided
;;;;   with. Default method: a LAYERED-POLICY of the options policy and, when
;;;;   :RATE-LIMIT-POLICY is given, of it as an INNER layer: it can only
;;;;   tighten (a forbid refuses; its permits' obligations add limits).
;;;;   Two evaluations per request, both with the same context facts:
;;;;     (method M)   the request method, lowercased
;;;;     (client A)   CLIENT-ADDRESS
;;;;     (key K)      the key
;;;;     (route R)    the request property :ROUTE, when a string
;;;;     (user U)     the request property :USER, when a string
;;;;   (names are compared case-insensitively by policy-protocol).
;;;;   1. action "limit", resource: the route when known, else the path.
;;;;      Which limits apply: the obligations (limit N SECONDS) of the permit
;;;;      (EVALUATE-POLICY honours the kind "limit"); every one is enforced.
;;;;      The options policy "rate-limit-options" permits every request here,
;;;;      with (limit N SECONDS) when :RATE-LIMIT is given. :NO-DECISION or a
;;;;      permit without limits: nothing is counted. :FORBID or :ASK: refused.
;;;;   2. Each limit's bucket is taken (BUCKETS below), in order, stopping at
;;;;      the first that is empty. Then action "request", resource: the key,
;;;;      the context facts plus (over-limit) when a bucket was empty. The
;;;;      options policy forbids it then (rule "rate-limit-exceeded") and else
;;;;      permits it (rule "within-limits"). Anything but :PERMIT: refused.
;;;;   POLICY-PROTOCOL and LOGIC-PROTOCOL conditions pass through unwrapped.
;;;;
;;;; BUCKETS (GCRA, the token bucket as one number)
;;;;
;;;;   A limit (N SECONDS) for key K is kept in the store under
;;;;   PREFIX K ":" N "/" SECONDS as the theoretical arrival time TAT, an
;;;;   integer count of 1/N microseconds on the clock, so T is a whole number
;;;;   of them and a burst at one clock reading admits exactly N (a store may
;;;;   give it back as text: parsed).
;;;;   With NOW the clock reading and T = SECONDS / N:
;;;;     tat = max(stored TAT or NOW, NOW); new = tat + T
;;;;     allowed when new - NOW <= SECONDS; then TAT := new (CACHE-CAS, so
;;;;     concurrent requests on one bucket never over-admit; a lost race
;;;;     retries), with TTL new - NOW: the entry is gone once the bucket is
;;;;     full again. A refused request writes nothing.
;;;;   BUCKET readers: BUCKET-LIMIT (N), BUCKET-PERIOD (SECONDS),
;;;;   BUCKET-ALLOWED-P, BUCKET-REMAINING (tokens left, an integer),
;;;;   BUCKET-RESET (whole seconds until the bucket is full),
;;;;   BUCKET-RETRY-AFTER (whole seconds until a token, for a refused bucket;
;;;;   NIL when allowed). Seconds are rounded up.
;;;;   A stored value that is not an integer (or integer text) signals
;;;;   RATE-LIMIT-STATE-ERROR (an ERROR; readers -KEY, -VALUE) with restart
;;;;   CONTINUE: start from a full bucket.
;;;;
;;;; THE DECISION
;;;;
;;;;   (CHECK-RATE-LIMIT handler request) → a RATE-LIMIT-DECISION. It takes
;;;;   tokens: call it once per request (HANDLE does).
;;;;     RATE-LIMIT-DECISION-ALLOWED-P        true when the request goes on
;;;;     RATE-LIMIT-DECISION-KEY              the key
;;;;     RATE-LIMIT-DECISION-BUCKETS          the BUCKETs taken, in order
;;;;     RATE-LIMIT-DECISION-RETRY-AFTER      the empty bucket's retry-after,
;;;;                                          or NIL
;;;;     RATE-LIMIT-DECISION-LIMIT-DECISION   policy-protocol decision, step 1
;;;;     RATE-LIMIT-DECISION-REQUEST-DECISION policy-protocol decision, step 2
;;;;                                          (NIL when step 1 refused or
;;;;                                          nothing was counted)
;;;;   (EXPLAIN-RATE-LIMIT decision &optional stream) → text (a string; with
;;;;   STREAM, written there and NIL returned): one line, "Rate limit allows
;;;;   key K." or "Rate limit refused: key K (rule ID, layer L)." plus, for an
;;;;   empty bucket, " Limit N per S s exceeded; retry after R s." and the
;;;;   rule's feedback; then POLICY-PROTOCOL:POLICY-EXPLAIN of the deciding
;;;;   policy decision.
;;;;
;;;; HANDLE :AROUND on (RATE-LIMIT-HANDLER CLACK-REQUEST)
;;;;   * Refused: SIGNALs RATE-LIMITED (a CONDITION, not an error; reader
;;;;     RATE-LIMITED-DECISION; report: the first line of EXPLAIN-RATE-LIMIT),
;;;;     then answers 429 at once (inner layers do not run): Content-Type
;;;;     "text/plain; charset=utf-8", body "Too Many Requests", Retry-After
;;;;     when a bucket was empty, and the RateLimit-* headers when on.
;;;;   * Allowed: (map-response (call-next-method) f), F adding the
;;;;     RateLimit-* headers (when on and some bucket was taken) to the
;;;;     immediate response or the streamed head, in a new list.
;;;;   Other request classes pass through.
;;;;
;;;; RATE-LIMIT-HEADERS decision → plist
;;;;   IETF draft-ietf-httpapi-ratelimit-headers-06 fields, for the bucket
;;;;   with the fewest tokens left (the first such): :RATELIMIT-LIMIT N,
;;;;   :RATELIMIT-REMAINING, :RATELIMIT-RESET (seconds), and
;;;;   :RATELIMIT-POLICY "N;w=S" for every bucket, ", "-separated, in order.
;;;;   NIL when no bucket was taken.
;;;;
;;;; Out of scope: cost per request (one token each), shared clocks across
;;;; hosts (use NTP), X-Forwarded-For parsing (a proxy layer sets
;;;; :CLIENT-ADDRESS), the newer single RateLimit / RateLimit-Policy fields.

(in-package #:middleware-rate-limit)

;;; Options

(defun %unix-seconds ()
  "The default clock: Unix time in seconds, a rational, from datetime-protocol."
  (let ((now (datetime-protocol:now)))
    (+ (datetime-protocol:instant-seconds now)
       (/ (datetime-protocol:instant-nanos now) 1000000000))))

(defun %default-store ()
  (or cache-protocol:*cache-backend* (cache-protocol:make-in-memory-ttl-cache)))

(defun client-address (request)
  "The client address of REQUEST (file header)."
  (let ((property (request-property request :client-address))
        (remote (getf (clack-request-env request) :remote-addr)))
    (cond ((stringp property) property)
          ((stringp remote) remote)
          (t "unknown"))))

(deftype %limit () '(or null (cons (integer 1) (cons (integer 1) null))))

(defclass rate-limit-handler (handler)
  ((%limit :initarg :rate-limit :initform nil :accessor rate-limit-handler-limit)
   (%key :initarg :rate-limit-key :initform #'client-address :accessor rate-limit-handler-key)
   (%store :initarg :rate-limit-store :initform (%default-store)
           :reader rate-limit-handler-store)
   (%policy :initarg :rate-limit-policy :initform nil :accessor rate-limit-handler-policy)
   (%clock :initarg :rate-limit-clock :initform #'%unix-seconds
           :accessor rate-limit-handler-clock)
   (%prefix :initarg :rate-limit-prefix :initform "rate-limit:"
            :accessor rate-limit-handler-prefix)
   (%headers :initarg :rate-limit-headers :initform t :accessor rate-limit-handler-headers)
   ;; (key . policy) of the last built layered policy. A cell is never
   ;; changed; the lock guards only reading and replacing it.
   (%policy-cache :initform nil)
   (%policy-lock :initform (bt2:make-lock :name "middleware-rate-limit policy cache")))
  (:documentation "Mixin enforcing token-bucket rate limits (file header)."))

(defmethod initialize-instance :after ((handler rate-limit-handler) &key)
  (check-type (slot-value handler '%limit) %limit))

(defgeneric rate-limit-policy (handler request)
  (:documentation "The policy-protocol policy REQUEST is decided with (file header, THE POLICY)."))

;;; Conditions

(define-condition rate-limit-state-error (error)
  ((key :initarg :key :reader rate-limit-state-error-key
        :documentation "The store key.")
   (value :initarg :value :reader rate-limit-state-error-value
          :documentation "The value found there."))
  (:report (lambda (c s)
             (format s "Rate-limit state under ~S is not an integer: ~S"
                     (rate-limit-state-error-key c) (rate-limit-state-error-value c))))
  (:documentation "A stored bucket that is not an integer (file header, BUCKETS)."))

(define-condition rate-limited (condition)
  ((decision :initarg :decision :reader rate-limited-decision
             :documentation "The RATE-LIMIT-DECISION."))
  (:report (lambda (c s)
             (write-string (%explain-line (rate-limited-decision c)) s)))
  (:documentation "Signalled (not an error) for a refused request (file header, HANDLE)."))

;;; The policy

(defun %options-policy (limit)
  (policy-protocol:make-policy
   :name "rate-limit-options"
   :rules (list (if limit
                    `(permit :id "default-limit" :action "limit"
                             :obligation (limit ,@limit))
                    '(permit :id "no-default-limit" :action "limit"))
                '(forbid :id "rate-limit-exceeded" :action "request" :when (over-limit)
                  :feedback "Too many requests for this key.")
                '(permit :id "within-limits" :action "request"))))

(defmethod rate-limit-policy ((handler rate-limit-handler) request)
  "The options policy, plus :RATE-LIMIT-POLICY as an INNER layer (file header)."
  (declare (ignore request))
  (let* ((limit (rate-limit-handler-limit handler))
         (named (rate-limit-handler-policy handler))
         (layer (if (symbolp named)
                    (and named (or (policy-protocol:find-policy named) named))
                    named))
         (key (list (copy-list limit) layer))
         (cell (bt2:with-lock-held ((slot-value handler '%policy-lock))
                 (slot-value handler '%policy-cache))))
    (if (and cell (equal key (car cell)))
        (cdr cell)
        (let ((policy (apply #'policy-protocol:make-layered-policy
                             (%options-policy limit) (and layer (list layer)))))
          (bt2:with-lock-held ((slot-value handler '%policy-lock))
            (setf (slot-value handler '%policy-cache) (cons key policy)))
          policy))))

;;; Buckets

(defclass bucket ()
  ((limit :initarg :limit :reader bucket-limit)
   (period :initarg :period :reader bucket-period)
   (allowed-p :initarg :allowed-p :reader bucket-allowed-p)
   (remaining :initarg :remaining :reader bucket-remaining)
   (reset :initarg :reset :reader bucket-reset)
   (retry-after :initarg :retry-after :initform nil :reader bucket-retry-after))
  (:documentation "One limit's bucket after a request (file header, BUCKETS)."))

(defun %stored-tat (key value)
  "VALUE (integer, integer text or NIL) as an integer, or NIL.
A bad value: RATE-LIMIT-STATE-ERROR, restart CONTINUE (NIL)."
  (cond ((null value) nil)
        ((integerp value) value)
        ((and (stringp value) (plusp (length value))
              (every #'digit-char-p value))
         (parse-integer value))
        (t (restart-case (error 'rate-limit-state-error :key key :value value)
             (continue ()
               :report "Start from a full bucket."
               nil)))))

(defun %take (store key limit period clock)
  "Take one token from the bucket (LIMIT PERIOD) under KEY at CLOCK (seconds)
→ a BUCKET. Times are kept in ticks of 1/LIMIT µs, so T = PERIOD * 10^6 ticks."
  (let* ((us-ticks limit)
         (now (floor (* clock 1000000 us-ticks)))
         (interval (* period 1000000))
         (period-ticks (* interval limit)))
    (flet ((secs (ticks) (max 0 (ceiling ticks (* 1000000 us-ticks)))))
      (loop
        (let* ((stored (cache-protocol:cache-get store key))
               (tat (max (or (%stored-tat key stored) now) now))
               (new (+ tat interval)))
          (when (> (- new now) period-ticks)
            (return (make-instance 'bucket :limit limit :period period :allowed-p nil
                                           :remaining 0
                                           :reset (secs (- tat now))
                                           :retry-after (max 1 (secs (- new now period-ticks))))))
          (when (handler-case
                    (progn (cache-protocol:cache-cas store key stored new
                                                     :ttl (/ (- new now) (* 1000000 us-ticks)))
                           t)
                  ;; Another request moved the bucket first: read it again.
                  (cache-protocol:cache-cas-mismatch () nil))
            (return (make-instance 'bucket :limit limit :period period :allowed-p t
                                           :remaining (floor (- period-ticks (- new now))
                                                             interval)
                                           :reset (secs (- new now))))))))))

;;; The decision

(defclass rate-limit-decision ()
  ((allowed-p :initarg :allowed-p :reader rate-limit-decision-allowed-p)
   (key :initarg :key :reader rate-limit-decision-key)
   (buckets :initarg :buckets :initform '() :reader rate-limit-decision-buckets)
   (limit-decision :initarg :limit-decision :reader rate-limit-decision-limit-decision)
   (request-decision :initarg :request-decision :initform nil
                     :reader rate-limit-decision-request-decision))
  (:documentation "How a request was decided (file header, THE DECISION)."))

(defun rate-limit-decision-retry-after (decision)
  "The empty bucket's retry-after in seconds, or NIL."
  (let ((empty (find-if-not #'bucket-allowed-p (rate-limit-decision-buckets decision))))
    (and empty (bucket-retry-after empty))))

(defun %permit-p (decision)
  (eq :permit (policy-protocol:decision-effect decision)))

(defun %context (request key)
  (let ((method (getf (clack-request-env request) :request-method))
        (route (request-property request :route))
        (user (request-property request :user)))
    (append (and (typep method '(or string symbol))
                 (list (list "method" (string-downcase (string method)))))
            (list (list "client" (client-address request))
                  (list "key" key))
            (and (stringp route) (list (list "route" route)))
            (and (stringp user) (list (list "user" user))))))

(defun %limits (decision)
  "The (N SECONDS) of the permit DECISION's limit obligations, in order."
  (loop for (kind . args) in (policy-protocol:decision-obligations decision)
        when (and (equal kind "limit") (= 2 (length args)) (every #'integerp args)
                  (every #'plusp args))
          collect args))

(defun %limit-decision (policy request context)
  "Step 1 (file header, THE POLICY): which limits apply."
  (let ((route (request-property request :route))
        (path (getf (clack-request-env request) :path-info)))
    (policy-protocol:evaluate-policy
     policy (list :action "limit"
                  :resources (list (cond ((stringp route) route)
                                         ((stringp path) path)
                                         (t "")))
                  :context context)
     :obligations '("limit"))))

(defun %take-buckets (handler key limits)
  "Take a token from each limit's bucket, in order, up to the first empty one."
  (let ((store (rate-limit-handler-store handler))
        (clock (funcall (rate-limit-handler-clock handler))))
    (loop for (n seconds) in limits
          for bucket = (%take store
                              (format nil "~A~A:~D/~D"
                                      (rate-limit-handler-prefix handler) key n seconds)
                              n seconds clock)
          collect bucket
          until (not (bucket-allowed-p bucket)))))

(defun check-rate-limit (handler request)
  "Decide REQUEST and take its tokens → a RATE-LIMIT-DECISION (file header)."
  (let ((key (funcall (rate-limit-handler-key handler) request)))
    (check-type key string)
    (let* ((policy (rate-limit-policy handler request))
           (context (%context request key))
           (limit-decision (%limit-decision policy request context))
           (open (member (policy-protocol:decision-effect limit-decision)
                         '(:permit :no-decision)))
           (limits (and (%permit-p limit-decision) (%limits limit-decision))))
      (if (null limits)
          (make-instance 'rate-limit-decision :allowed-p (and open t) :key key
                                              :limit-decision limit-decision)
          (let* ((buckets (%take-buckets handler key limits))
                 (over (notevery #'bucket-allowed-p buckets))
                 (request-decision
                   (policy-protocol:evaluate-policy
                    policy (list :action "request" :resources (list key)
                                 :context (if over (cons (list "over-limit") context) context)))))
            (make-instance 'rate-limit-decision
                           :allowed-p (%permit-p request-decision)
                           :key key :buckets buckets
                           :limit-decision limit-decision
                           :request-decision request-decision))))))

(defun %deciding (decision)
  "The policy decision that decided: step 2 when it ran, else step 1."
  (or (rate-limit-decision-request-decision decision)
      (rate-limit-decision-limit-decision decision)))

(defun %explain-line (decision)
  (let* ((policy-decision (%deciding decision))
         (rule (policy-protocol:decision-rule policy-decision))
         (layer (policy-protocol:decision-layer policy-decision))
         (empty (find-if-not #'bucket-allowed-p (rate-limit-decision-buckets decision))))
    (if (rate-limit-decision-allowed-p decision)
        (format nil "Rate limit allows key ~S." (rate-limit-decision-key decision))
        (format nil "Rate limit refused: key ~S~@[ (rule ~{~A~@[, layer ~A~]~})~].~
                     ~@[ Limit ~{~D per ~D s exceeded; retry after ~D s.~}~]~@[ ~A~]"
                (rate-limit-decision-key decision)
                (and rule (list (policy-protocol:policy-rule-id rule)
                                (and layer (policy-protocol:policy-name layer))))
                (and empty (list (bucket-limit empty) (bucket-period empty)
                                 (bucket-retry-after empty)))
                (policy-protocol:decision-feedback policy-decision)))))

(defun explain-rate-limit (decision &optional stream)
  "DECISION as text (file header, THE DECISION)."
  (flet ((emit (s)
           (write-line (%explain-line decision) s)
           (policy-protocol:policy-explain (%deciding decision) s)))
    (if stream
        (progn (emit stream) nil)
        (with-output-to-string (s) (emit s)))))

;;; HTTP

(defun rate-limit-headers (decision)
  "The RateLimit-* headers for DECISION as a plist (file header)."
  (let ((buckets (rate-limit-decision-buckets decision)))
    (when buckets
      (let ((tightest (reduce (lambda (a b)
                                (if (< (bucket-remaining b) (bucket-remaining a)) b a))
                              buckets)))
        (list :ratelimit-limit (princ-to-string (bucket-limit tightest))
              :ratelimit-remaining (princ-to-string (bucket-remaining tightest))
              :ratelimit-reset (princ-to-string (bucket-reset tightest))
              :ratelimit-policy (format nil "~{~A~^, ~}"
                                        (mapcar (lambda (b)
                                                  (format nil "~D;w=~D"
                                                          (bucket-limit b) (bucket-period b)))
                                                buckets)))))))

(defun %refusal (handler decision)
  (let ((retry-after (rate-limit-decision-retry-after decision)))
    (list 429
          (append (list :content-type "text/plain; charset=utf-8")
                  (and retry-after (list :retry-after (princ-to-string retry-after)))
                  (and (rate-limit-handler-headers handler) (rate-limit-headers decision)))
          (list "Too Many Requests"))))

(defmethod handle :around ((handler rate-limit-handler) (request clack-request))
  "Refuse with 429, or go on and add the RateLimit-* headers (file header)."
  (let ((decision (check-rate-limit handler request)))
    (cond ((not (rate-limit-decision-allowed-p decision))
           (signal 'rate-limited :decision decision)
           (%refusal handler decision))
          ((and (rate-limit-handler-headers handler) (rate-limit-decision-buckets decision))
           (let ((headers (rate-limit-headers decision)))
             (map-response (call-next-method)
                           (lambda (response)
                             (if (and (consp response) (listp (second response)))
                                 (list* (first response)
                                        (append (second response) headers)
                                        (cddr response))
                                 response)))))
          (t (call-next-method)))))
