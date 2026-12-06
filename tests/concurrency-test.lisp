;;;; Many threads on one bucket: exactly the burst is admitted.
;;;; CHECK-RATE-LIMIT, not HANDLE: bordeaux-threads 0.9.4 JOIN-THREAD reports
;;;; ABNORMAL-EXIT for any condition signalled in the thread (RATE-LIMITED),
;;;; even when the thread returns normally.

(in-package #:middleware-rate-limit/tests)

(deftest concurrent-requests-admit-the-burst
  (let* ((*now* 0)
         (h (%handler :rate-limit '(50 3600)))
         (counts
           (mapcar #'bt2:join-thread
                   (loop repeat 8
                         collect (bt2:make-thread
                                  (lambda ()
                                    (let ((*now* 0))
                                      (loop repeat 20
                                            count (rate-limit-decision-allowed-p
                                                   (check-rate-limit h (%request)))))))))))
    (ok (= 50 (reduce #'+ counts)) "160 requests, 50 admitted")))
