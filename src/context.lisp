(in-package #:cl-stack-impeller)

;;; An Impeller context on the caller's OpenGL ES context. Impeller asks for its GL
;;; functions through a C callback, on the calling thread and only while it makes
;;; the context, so the Lisp resolver reaches the callback through a dynamic
;;; binding around that one call: nothing of it is left when the call returns.

(defvar *resolver* nil
  "The resolver of the MAKE-OPENGL-ES-CONTEXT that is running, or NIL.")

(defvar *resolver-error* nil
  "The error the running resolver signalled, or NIL.")

(defun resolved-address (resolver name)
  "The foreign pointer RESOLVER gives for the GL function NAME, or NIL when it has
none."
  (let ((address (funcall resolver name)))
    (check-type address (or null cffi:foreign-pointer))
    (and address (not (cffi:null-pointer-p address)) address)))

(cffi:defcallback resolve-gl-function :pointer ((name :string) (user-data :pointer))
  (declare (ignore user-data))
  ;; An error must not unwind through Impeller's frames. It is kept, Impeller is
  ;; told that there is no such function, and MAKE-OPENGL-ES-CONTEXT signals it
  ;; once Impeller has returned.
  (or (and *resolver*
           (null *resolver-error*)
           (handler-case (resolved-address *resolver* name)
             (error (condition)
               (setf *resolver-error* condition)
               nil)))
      (cffi:null-pointer)))

(defun make-opengl-es-context (resolver)
  "An ImpellerContext on the OpenGL ES context that is current on this thread. The
caller releases it (type :CONTEXT of WITH-IMPELLER-HANDLES) before the GL context
goes. RESOLVER is a function of a GL function's name, a string, that returns its
foreign pointer, or NIL or a null pointer when there is none. It is called only
before this function returns, and must not unwind. No context:
IMPELLER-CALL-ERROR. An error RESOLVER signals is signalled here."
  (let* ((*resolver* resolver)
         (*resolver-error* nil)
         (context (with-impeller-float-traps
                    (cl-stack-impeller.ffi:impeller-context-create-open-gles-new
                     cl-stack-impeller.ffi:+impeller-version+
                     (cffi:callback resolve-gl-function)
                     (cffi:null-pointer)))))
    (cond (*resolver-error*
           (unless (cffi:null-pointer-p context)
             (with-impeller-float-traps
               (cl-stack-impeller.ffi:impeller-context-release context)))
           (error *resolver-error*))
          ((cffi:null-pointer-p context)
           (error 'impeller-call-error :function "ImpellerContextCreateOpenGLESNew"))
          (t context))))
