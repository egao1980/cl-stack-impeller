(in-package #:cl-stack-impeller)

(defun library-version ()
  "ImpellerGetVersion of the loaded library as \"MAJOR.MINOR.PATCH\"."
  (let ((packed (with-impeller-float-traps (cl-stack-impeller.ffi:impeller-get-version))))
    (format nil "~D.~D.~D"
            (ldb (byte 7 22) packed)
            (ldb (byte 10 12) packed)
            (ldb (byte 12 0) packed))))

(defun check-impeller-version (&optional (expected (cl-stack-impeller.ffi:impeller-header-version)))
  "The loaded library's version when it equals EXPECTED (default: the version of
the header the bindings were generated from). Else IMPELLER-VERSION-MISMATCH, with
the restart CONTINUE (return the library's version)."
  (let ((actual (library-version)))
    (if (string= expected actual)
        actual
        (restart-case
            (error 'impeller-version-mismatch :expected expected :actual actual)
          (continue ()
            :report "Use the loaded Impeller library."
            actual)))))

;; At ASDF load. After CONTINUE from IMPELLER-LIBRARY-NOT-FOUND there is no
;; library to ask.
(when (impeller-library-path)
  (check-impeller-version))
