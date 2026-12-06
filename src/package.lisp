(defpackage #:middleware-rate-limit
  (:use #:cl #:middleware-protocol #:middleware-backend-clack)
  (:nicknames #:stack-middleware-rate-limit)
  (:documentation "RATE-LIMIT-HANDLER, the rate-limit mixin of middleware-protocol for Clack
requests: token buckets (GCRA) on cache-protocol, limits and refusals decided on
policy-protocol (file header of rate-limit.lisp).")
  (:export
   #:rate-limit-handler
   #:rate-limit-handler-limit
   #:rate-limit-handler-key
   #:rate-limit-handler-store
   #:rate-limit-handler-policy
   #:rate-limit-handler-clock
   #:rate-limit-handler-prefix
   #:rate-limit-handler-headers
   #:client-address
   #:rate-limit-policy
   ;; the decision
   #:check-rate-limit
   #:rate-limit-decision
   #:rate-limit-decision-allowed-p
   #:rate-limit-decision-key
   #:rate-limit-decision-buckets
   #:rate-limit-decision-retry-after
   #:rate-limit-decision-limit-decision
   #:rate-limit-decision-request-decision
   #:explain-rate-limit
   #:rate-limit-headers
   ;; one bucket's state
   #:bucket
   #:bucket-limit
   #:bucket-period
   #:bucket-allowed-p
   #:bucket-remaining
   #:bucket-reset
   #:bucket-retry-after
   ;; conditions
   #:rate-limited
   #:rate-limited-decision
   #:rate-limit-state-error
   #:rate-limit-state-error-key
   #:rate-limit-state-error-value))
