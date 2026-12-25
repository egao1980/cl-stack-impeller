(in-package #:cl-stack-impeller)

(defun library-version ()
  "ImpellerGetVersion of the loaded library as \"MAJOR.MINOR.PATCH\", and its variant,
an integer: together all 32 bits of IMPELLER_MAKE_VERSION."
  (let ((packed (with-impeller-float-traps (cl-stack-impeller.ffi:impeller-get-version))))
    (values (format nil "~D.~D.~D"
                    (ldb (byte 7 22) packed)
                    (ldb (byte 10 12) packed)
                    (ldb (byte 12 0) packed))
            (ldb (byte 3 29) packed))))

(defun check-impeller-version (&optional (expected (cl-stack-impeller.ffi:impeller-header-version)))
  "The loaded library's version when it equals EXPECTED (default: the version of
the header the bindings were generated from) and its variant is the header's:
Impeller refuses a context unless the whole packed version is its own. Else
IMPELLER-VERSION-MISMATCH, with the restart CONTINUE (return the library's version)."
  (multiple-value-bind (actual variant) (library-version)
    (flet ((refuse (expected-text actual-text)
             (restart-case
                 (error 'impeller-version-mismatch :expected expected-text :actual actual-text)
               (continue ()
                 :report "Use the loaded Impeller library."
                 actual))))
      (cond ((string/= expected actual)
             (refuse expected actual))
            ((/= variant cl-stack-impeller.ffi:+impeller-version-variant+)
             (refuse (format nil "~A (variant ~D)" expected
                             cl-stack-impeller.ffi:+impeller-version-variant+)
                     (format nil "~A (variant ~D)" actual variant)))
            (t actual)))))

;; At ASDF load. After CONTINUE from IMPELLER-LIBRARY-NOT-FOUND there is no
;; library to ask.
(when (impeller-library-path)
  (check-impeller-version))
