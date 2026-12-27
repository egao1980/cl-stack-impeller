(defpackage #:cl-stack-impeller
  (:use #:cl)
  (:documentation "Impeller binding for cl-stack UI backends: library loading, conditions, handles, an OpenGL ES context and a framebuffer to read back. The generated functions are in CL-STACK-IMPELLER.FFI. Apps do not call it.")
  (:export
   ;; the native library
   #:impeller-platform
   #:impeller-library-path
   #:load-impeller-library
   #:check-impeller-version
   ;; conditions and the one restart name CL does not have
   #:impeller-error
   #:impeller-library-not-found
   #:impeller-library-not-found-platform
   #:impeller-library-not-found-overlay
   #:impeller-library-not-found-tried
   #:impeller-version-mismatch
   #:impeller-version-mismatch-expected
   #:impeller-version-mismatch-actual
   #:impeller-call-error
   #:impeller-call-error-function
   #:impeller-framebuffer-destroyed
   #:impeller-framebuffer-destroyed-framebuffer
   #:retry
   ;; calls and handles
   #:call-with-impeller-float-traps
   #:with-impeller-float-traps
   #:with-impeller-handles
   ;; OpenGL ES
   #:make-opengl-es-context
   #:framebuffer
   #:make-framebuffer
   #:framebuffer-name
   #:framebuffer-width
   #:framebuffer-height
   #:bind-framebuffer
   #:unbind-framebuffer
   #:read-framebuffer
   #:destroy-framebuffer
   #:with-opengl-es-context
   #:delete-leftover-framebuffers
   #:impeller-null-argument
   #:impeller-null-argument-function
   #:impeller-null-argument-parameter
   #:save-layer
   #:glyph-bounds))
