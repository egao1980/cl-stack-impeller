(defpackage #:cl-stack-impeller
  (:use #:cl)
  (:documentation "Impeller binding for cl-stack UI backends: library loading, conditions, handles, a context on OpenGL ES or Metal, and a target to draw into and read back. The generated functions are in CL-STACK-IMPELLER.FFI. Apps do not call it.")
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
   #:impeller-metal-unavailable
   #:impeller-metal-unavailable-platform
   #:retry
   ;; calls and handles
   #:call-with-impeller-float-traps
   #:with-impeller-float-traps
   #:with-impeller-handles
   ;; either graphics interface: a resolver of OpenGL ES functions, or :METAL
   #:make-impeller-context
   #:with-impeller-context
   #:draw-display-list
   #:framebuffer
   #:make-framebuffer
   #:framebuffer-name
   #:framebuffer-width
   #:framebuffer-height
   #:bind-framebuffer
   #:unbind-framebuffer
   #:read-framebuffer
   #:destroy-framebuffer
   ;; OpenGL ES
   #:make-opengl-es-context
   #:with-opengl-es-context
   #:delete-leftover-framebuffers
   ;; Metal
   #:metal-device-name
   #:with-metal-autorelease-pool
   #:impeller-null-argument
   #:impeller-null-argument-function
   #:impeller-null-argument-parameter
   #:save-layer
   #:glyph-bounds))
