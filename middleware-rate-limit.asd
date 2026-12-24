(defsystem "middleware-rate-limit"
  :version "0.1.1"
  :description "middleware-protocol mixin RATE-LIMIT-HANDLER: token-bucket rate limits on cache-protocol, limits decided on policy-protocol, 429 with Retry-After"
  :author "Nikolai Matiushev"
  :license "MIT"
  :depends-on ((:version "middleware-protocol" "0.4.0")
               (:version "middleware-backend-clack" "0.2.0")
               (:version "cache-protocol" "0.2.0")
               (:version "policy-protocol" "0.4.1")
               (:version "logic-protocol" "0.3.0")
               (:version "logic-backend-datalog" "0.3.0")
               (:version "datetime-protocol" "0.5.1")
               "bordeaux-threads")
  :pathname "src"
  :serial t
  :components ((:file "package")
               (:file "rate-limit"))
  :in-order-to ((test-op (test-op "middleware-rate-limit/tests"))))

(defsystem "middleware-rate-limit/tests"
  :depends-on ("middleware-rate-limit"
               "middleware-backend-clack"
               "cache-protocol"
               "policy-protocol"
               "bordeaux-threads"
               (:version "rove" "0.15.1")
               (:version "rove-fixtures" "0.1.2"))
  :pathname "tests"
  :serial t
  :components ((:file "package")
               (:file "support")
               (:file "bucket-test")
               (:file "http-test")
               (:file "policy-test")
               (:file "concurrency-test"))
  :perform (test-op (o c)
             (unless (symbol-call :rove :run c)
               (error "tests failed for ~A" (component-name c)))))
