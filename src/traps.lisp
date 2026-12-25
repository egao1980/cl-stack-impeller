(in-package #:cl-stack-impeller)

;;; Every call into Impeller or GL runs with the float traps masked. The functions
;;; of this package mask their own, the generated ones mask nothing.

(defun call-with-impeller-float-traps (thunk)
  "Call THUNK with the float traps :invalid, :divide-by-zero, :overflow and
:inexact masked, and return its values. Impeller and the GL drivers compute with them."
  (float-features:with-float-traps-masked (:invalid :divide-by-zero :overflow :inexact)
    (funcall thunk)))

(defmacro with-impeller-float-traps (&body body)
  "Run BODY as CALL-WITH-IMPELLER-FLOAT-TRAPS does."
  `(call-with-impeller-float-traps (lambda () ,@body)))
