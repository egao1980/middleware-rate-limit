(defsystem "middleware-rate-limit"
  :version "0.0.1"
  :description "middleware-protocol mixin RATE-LIMIT-HANDLER: token-bucket rate limits on cache-protocol, limits decided on policy-protocol, 429 with Retry-After"
  :author "egao1980"
  :license "MIT"
  :depends-on ((:version "middleware-protocol" "0.4.0"))
  :pathname "src"
  :components ((:file "package")))
