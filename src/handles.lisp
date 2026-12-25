(in-package #:cl-stack-impeller)

;;; Handles with dynamic extent. The types are not listed here: a handle type is
;;; what the header has an Impeller<Type>Release function for.

(defparameter *release-functions*
  (let ((prefix "IMPELLER-") (suffix "-RELEASE"))
    (loop for (nil . function) in (cl-stack-impeller.ffi:impeller-bindings)
          for name = (symbol-name function)
          when (uiop:string-suffix-p name suffix)
            collect (cons (intern (subseq name (length prefix) (- (length name) (length suffix)))
                                  :keyword)
                          function)))
  "The release function of each handle type, such as
(:PAINT . CL-STACK-IMPELLER.FFI:IMPELLER-PAINT-RELEASE), in header order.")

(defun release-function (type)
  "The release function of the handle type TYPE. Called when a macro is expanded."
  (or (cdr (assoc type *release-functions*))
      (error "~S is not an Impeller handle type. The types are ~{~S~^ ~}."
             type (mapcar #'car *release-functions*))))

(defun form-function-name (form)
  "What IMPELLER-CALL-ERROR says failed when FORM gives NULL: the C name when FORM
calls a generated function, else FORM as text."
  (or (and (consp form)
           (car (rassoc (first form) (cl-stack-impeller.ffi:impeller-bindings))))
      (let ((*print-length* 4) (*print-level* 3) (*print-pretty* nil) (*print-readably* nil))
        (prin1-to-string form))))

(defun call-with-handle (function-name constructor release continuation)
  "Call CONTINUATION with the handle CONSTRUCTOR gives and return its values. The
handle is released once, on every way out. NULL is IMPELLER-CALL-ERROR."
  (let ((handle (funcall constructor)))
    (when (cffi:null-pointer-p handle)
      (error 'impeller-call-error :function function-name))
    (unwind-protect (funcall continuation handle)
      (with-impeller-float-traps (funcall release handle)))))

(defmacro with-impeller-handles ((&rest bindings) &body body)
  "Run BODY with each variable bound to an Impeller handle, and return its values.
A binding is (VARIABLE TYPE FORM); TYPE is a keyword, the C handle type without
Impeller (:PAINT, :DISPLAY-LIST-BUILDER). FORM makes the handle and sees the
variables before it. Every handle is released once on every way out, the last made
first. A FORM that gives NULL is IMPELLER-CALL-ERROR: BODY does not run, and the
handles made before it are released."
  (labels ((expand (bindings)
             (if (null bindings)
                 body
                 (destructuring-bind (variable type form) (first bindings)
                   (check-type variable (and symbol (not null)))
                   `((call-with-handle ,(form-function-name form)
                                       (lambda () ,form)
                                       #',(release-function type)
                                       (lambda (,variable) ,@(expand (rest bindings)))))))))
    `(locally ,@(expand bindings))))
