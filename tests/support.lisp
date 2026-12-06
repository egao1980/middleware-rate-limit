;;;; Test support: Clack envs, a virtual clock, handlers on an in-memory cache.

(in-package #:middleware-rate-limit/tests)

(defun %env (method path &key (addr "10.0.0.1") headers)
  (let ((table (make-hash-table :test 'equal)))
    (loop for (name value) on headers by #'cddr
          do (setf (gethash (string-downcase name) table) value))
    (list :request-method method :script-name "" :path-info path :query-string nil
          :server-name "localhost" :server-port 8080 :remote-addr addr :headers table)))

(defun %request (&key (method :get) (path "/x") (addr "10.0.0.1") properties)
  (make-instance 'clack-request :env (%env method path :addr addr) :properties properties))

(defvar *now* 0 "The virtual clock reading, seconds.")

(defun %clock () *now*)

(defvar *app-calls* 0)

(defun %app (env)
  (declare (ignore env))
  (incf *app-calls*)
  (list 200 (list :content-type "text/plain") (list "hi")))

(defun %handler (&rest initargs)
  "A RATE-LIMIT-HANDLER on the virtual clock and a fresh in-memory cache."
  (apply #'make-handler '(rate-limit-handler clack-handler)
         :app #'%app
         (append initargs
                 (list :rate-limit-clock #'%clock
                       :rate-limit-store (cache:make-in-memory-ttl-cache)))))

(defun %status (handler &rest request-args)
  (first (handle handler (apply #'%request request-args))))

(defun %header (response name)
  (loop for (key value) on (second response) by #'cddr
        when (string-equal (string key) (string name))
          return value))
