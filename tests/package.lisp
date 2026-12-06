(defpackage #:middleware-rate-limit/tests
  (:use #:cl #:rove #:middleware-protocol #:middleware-backend-clack #:middleware-rate-limit)
  (:local-nicknames (#:cache #:cache-protocol) (#:pol #:policy-protocol))
  (:documentation "Rove suite of middleware-rate-limit. Specification: the file header of
src/rate-limit.lisp."))
