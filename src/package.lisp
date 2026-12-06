(defpackage #:middleware-rate-limit
  (:use #:cl #:middleware-protocol)
  (:nicknames #:stack-middleware-rate-limit)
  (:documentation "Rate-limit mixin of middleware-protocol."))
