(in-package #:cl-stack-impeller)

;;; Conditions of the binding (CLHS 9). Restarts are established where the
;;; condition is signalled: LOAD-IMPELLER-LIBRARY and CHECK-IMPELLER-VERSION.
;;; RETRY is only a restart name: CL has none, so the package exports the symbol.

(define-condition impeller-error (error)
  ()
  (:documentation "The root of the errors cl-stack-impeller signals."))

(define-condition impeller-library-not-found (impeller-error)
  ((platform :initarg :platform :reader impeller-library-not-found-platform
             :documentation "The overlay pair of this image, such as \"windows-amd64\".")
   (overlay :initarg :overlay :reader impeller-library-not-found-overlay
            :documentation "The overlay directory of this platform, such as \"lib/windows-amd64/\".")
   (tried :initarg :tried :reader impeller-library-not-found-tried
          :documentation "The pathnames that were looked for, in search order."))
  (:documentation "No Impeller library file where the search looked. Restarts: USE-VALUE (a library file to load), RETRY (search again), CONTINUE (go on without the library).")
  (:report (lambda (condition stream)
             (format stream "The Impeller library of system cl-stack-impeller was not found for platform ~A (overlay ~A).~%Files tried:~{~%  ~A~}"
                     (impeller-library-not-found-platform condition)
                     (impeller-library-not-found-overlay condition)
                     (mapcar #'uiop:native-namestring
                             (impeller-library-not-found-tried condition))))))

(define-condition impeller-library-already-loaded (impeller-error)
  ((loaded :initarg :loaded :reader impeller-library-already-loaded-loaded)
   (requested :initarg :requested :reader impeller-library-already-loaded-requested))
  (:documentation "A second, different Impeller library file was asked for. One image holds one Impeller library.")
  (:report (lambda (condition stream)
             (format stream "The Impeller library ~A is loaded: system cl-stack-impeller cannot also load ~A."
                     (uiop:native-namestring (impeller-library-already-loaded-loaded condition))
                     (uiop:native-namestring (impeller-library-already-loaded-requested condition))))))

(define-condition impeller-version-mismatch (impeller-error)
  ((expected :initarg :expected :reader impeller-version-mismatch-expected
             :documentation "The version asked for: by default the version of the header. When only the variant differs, it ends in the variant: \"1.4.0 (variant 1)\".")
   (actual :initarg :actual :reader impeller-version-mismatch-actual
           :documentation "The version of the loaded library, with its variant when only that differs."))
  (:documentation "The loaded Impeller library is not the version asked for, or not the variant of the header. Restart: CONTINUE (use the loaded library).")
  (:report (lambda (condition stream)
             (format stream "The loaded Impeller library is version ~A, and version ~A was expected."
                     (impeller-version-mismatch-actual condition)
                     (impeller-version-mismatch-expected condition)))))

(define-condition impeller-call-error (impeller-error)
  ((function :initarg :function :reader impeller-call-error-function
             :documentation "The C name of the function, such as \"ImpellerPaintNew\" or \"glReadPixels\"; for a handle made by any other form, that form as text."))
  (:documentation "A call that had to give an object gave NULL, or a GL function could not be had or failed. Impeller has no error text to ask for: it writes to its own log.")
  (:report (lambda (condition stream)
             (format stream "~A failed, or could not be had."
                     (impeller-call-error-function condition)))))

(define-condition impeller-null-argument (impeller-error)
  ((function :initarg :function :reader impeller-null-argument-function
             :documentation "The C name of the function, such as \"ImpellerDisplayListBuilderSaveLayer\".")
   (parameter :initarg :parameter :reader impeller-null-argument-parameter
              :documentation "The C name of the parameter, such as \"bounds\"."))
  (:documentation "NULL for a parameter that Impeller reads without a check. The function was not called.")
  (:report (lambda (condition stream)
             (format stream "~A needs its argument ~A: it was NULL."
                     (impeller-null-argument-function condition)
                     (impeller-null-argument-parameter condition)))))

(define-condition impeller-framebuffer-destroyed (impeller-error)
  ((framebuffer :initarg :framebuffer :reader impeller-framebuffer-destroyed-framebuffer
                :documentation "The framebuffer that was destroyed."))
  (:documentation "BIND-FRAMEBUFFER or READ-FRAMEBUFFER was given a framebuffer that DESTROY-FRAMEBUFFER has destroyed. No GL call was made. There is no restart: the pixels are gone, and binding nothing would leave the caller drawing somewhere else.")
  (:report (lambda (condition stream)
             (format stream "~S is destroyed: it cannot be bound or read."
                     (impeller-framebuffer-destroyed-framebuffer condition)))))

(define-condition impeller-metal-unavailable (impeller-error)
  ((platform :initarg :platform :reader impeller-metal-unavailable-platform
             :documentation "The overlay pair of this image, such as \"linux-amd64\"."))
  (:documentation "Metal was asked for where there is none: it is part of macOS. Nothing was called. There is no restart: a context or a target of the other interface needs a resolver only the caller has.")
  (:report (lambda (condition stream)
             (format stream "Impeller draws through Metal on macOS only, and this is ~A: make an OpenGL ES context."
                     (impeller-metal-unavailable-platform condition)))))
