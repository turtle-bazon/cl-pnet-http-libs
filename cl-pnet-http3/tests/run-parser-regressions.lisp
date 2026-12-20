;;; Run the HTTP/3 parser and regression cases from test-parser-regressions.lisp.
;;;
;;; This starts no server and needs no event loop, but some cases read the
;;; generated test certificates.

(load (merge-pathnames "../../tests/pnet-backend.lisp"
                       (make-pathname :name nil :type nil :defaults *load-truename*)))

(require :asdf)
(asdf:load-system :cl-pnet-quic)
(asdf:load-system :cl-pnet-http3)
(ql:quickload :metabang-bind :silent t)

(load (merge-pathnames "test-parser-regressions.lisp"
                       (make-pathname :name nil :type nil :defaults *load-truename*)))

(let ((pass 0)
      (fail 0))
  (dolist (result (cl-pnet-quic-parser-tests::run-parser-regressions))
    (destructuring-bind (name passed detail) result
      (if passed
          (progn (incf pass) (format t "  PASS ~A~%" name))
          (progn (incf fail) (format t "  FAIL ~A  ~A~%" name detail)))))
  (format t "~%=== Parser regressions: ~A passed, ~A failed ===~%~%" pass fail)
  (force-output)
  (uiop:quit (if (zerop fail) 0 1)))
