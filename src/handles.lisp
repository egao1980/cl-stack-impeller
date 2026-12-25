(in-package #:cl-stack-impeller)

;;; Handles with dynamic extent. The types are not listed here: a handle type is
;;; what the header has an Impeller<Type>Release function for.

(defparameter *release-functions*
  (let ((prefix "IMPELLER-") (suffix "-RELEASE"))
    (loop for (nil . function) in (cl-stack-impeller.ffi:impeller-bindings)
          for name = (symbol-name function)
          for end = (- (length name) (length suffix))
          when (uiop:string-suffix-p name suffix)
            collect (if (and (uiop:string-prefix-p prefix name) (< (length prefix) end))
                        (cons (intern (subseq name (length prefix) end) :keyword) function)
                        (error "The release function ~A is not named ~A<type>~A: its handle type is not known."
                               name prefix suffix))))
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

(defun call-with-handles (function)
  "Call FUNCTION and return its values. Its argument is a function of a C name, a
release function and a handle: it returns the handle, which is then released once,
on every way out, the last one first. NULL is IMPELLER-CALL-ERROR."
  (let ((handles '()))
    (labels ((own (function-name release handle)
               (when (cffi:null-pointer-p handle)
                 (error 'impeller-call-error :function function-name))
               (push (cons release handle) handles)
               handle)
             (release-all ()
               (when handles
                 (destructuring-bind (release . handle) (pop handles)
                   ;; One that unwinds does not keep the others alive.
                   (unwind-protect (with-impeller-float-traps (funcall release handle))
                     (release-all))))))
      (unwind-protect (funcall function #'own)
        (release-all)))))

(defmacro with-impeller-handles ((&rest bindings) &body body)
  "Run BODY with each variable bound to an Impeller handle, and return its values.
A binding is (VARIABLE TYPE FORM); TYPE is a keyword, the C handle type without
Impeller (:PAINT, :DISPLAY-LIST-BUILDER). FORM makes the handle and sees the
variables before it. Declarations at the head of BODY are as in LET*. Every handle
is released once on every way out, the last made first. A FORM that gives NULL is
IMPELLER-CALL-ERROR: BODY does not run, and the handles made before it are released.
Only the releases run with float traps masked: the FORMs and BODY call Impeller
themselves, so put WITH-IMPELLER-FLOAT-TRAPS around the whole."
  (if (null bindings)
      `(locally ,@body)
      (let ((own (gensym "OWN")))
        `(call-with-handles
          (lambda (,own)
            (let* ,(loop for binding in bindings
                         collect (destructuring-bind (variable type form) binding
                                   (check-type variable (and symbol (not null)))
                                   `(,variable (funcall ,own ,(form-function-name form)
                                                        #',(release-function type) ,form))))
              ,@body))))))
