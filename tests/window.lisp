(in-package #:cl-stack-impeller/tests)

;;; The helpers that need a window library: a hidden SDL window, its OpenGL ES
;;; context, and GL calls of the tests' own. Only "cl-stack-impeller/tests" loads
;;; this file and cl-stack-sdl3; the headless tests run where SDL has no library.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (flet ((nickname (nickname package)
           (#+sbcl sb-ext:add-package-local-nickname
            #+miser miser-ext:add-package-local-nickname
            #+ccl ccl:add-package-local-nickname
            #+(or ecl abcl) ext:add-package-local-nickname
            nickname package)))
    (nickname '#:sdl3 '#:cl-stack-sdl3)
    (nickname '#:sdl '#:cl-stack-sdl3.ffi)))

(defmacro deftest-gl (name &body body)
  "DEFTEST of a case that needs OpenGL ES or Vulkan, which macOS does not have."
  `(deftest ,name
     (if (metal-platform-p)
         (skip "macOS has no OpenGL ES and no Vulkan")
         (progn ,@body))))

(defun resolve (name)
  "The resolver the tests give to cl-stack-impeller: the GL function NAME of
the current context, through SDL."
  (sdl:sdl-gl-get-proc-address name))

(defun gl-address (name)
  (let ((address (sdl:sdl-gl-get-proc-address name)))
    (when (cffi:null-pointer-p address)
      (error "The current GL context has no ~A." name))
    address))

(defmacro gl (name &rest types-and-values)
  "Call the GL function NAME of the current context, as CFFI:FOREIGN-FUNCALL."
  `(cffi:foreign-funcall-pointer (gl-address ,name) () ,@types-and-values))

(defun gl-error ()
  (gl "glGetError" :unsigned-int))

(defun gl-string (name)
  (gl "glGetString" :unsigned-int name :string))

(defun gl-integer (name)
  (cffi:with-foreign-object (value :int)
    (setf (cffi:mem-ref value :int) -1)
    (gl "glGetIntegerv" :unsigned-int name :pointer value :void)
    (cffi:mem-ref value :int)))

(defun gl-attachment (attachment parameter)
  "glGetFramebufferAttachmentParameteriv of the bound framebuffer."
  (cffi:with-foreign-object (value :int)
    (setf (cffi:mem-ref value :int) -1)
    (gl "glGetFramebufferAttachmentParameteriv"
        :unsigned-int +gl-framebuffer+ :unsigned-int attachment :unsigned-int parameter
        :pointer value :void)
    (cffi:mem-ref value :int)))

(defun gl-clear (red green blue alpha &optional box)
  "Clear the bound framebuffer to a colour; with BOX (x y width height in GL's
window coordinates, whose origin is the bottom left corner), only that box."
  (when box
    (gl "glEnable" :unsigned-int +gl-scissor-test+ :void)
    (destructuring-bind (x y width height) box
      (gl "glScissor" :int x :int y :int width :int height :void)))
  (gl "glClearColor" :float red :float green :float blue :float alpha :void)
  (gl "glClear" :unsigned-int +gl-color-buffer-bit+ :void)
  (when box
    (gl "glDisable" :unsigned-int +gl-scissor-test+ :void)))

(defun call-with-gl-window (width height function)
  "Call FUNCTION with a hidden SDL window of WIDTH by HEIGHT whose OpenGL ES
3.0 context is current, on this thread, float traps masked. SDL is opened
before and closed after; the context and the window are destroyed on every way
out, after FUNCTION has returned. A window or a context that cannot be made is
an error and the test fails: never a skip, and no other profile is tried."
  (impeller:call-with-impeller-float-traps
   (lambda ()
     (sdl3:call-with-sdl3-float-traps
      (lambda ()
        (sdl3:open-sdl3 :subsystems '(:video :events))
        (unwind-protect
             (progn
               ;; As a host on Linux does it: EGL under X11 too, where SDL would take GLX.
               (when (uiop:os-unix-p) (sdl:sdl-set-hint "SDL_VIDEO_FORCE_EGL" "1"))
               (sdl:sdl-gl-reset-attributes)
               (unless (and (sdl:sdl-gl-set-attribute sdl:+sdl-gl-context-profile-mask+
                                                      sdl:+sdl-gl-context-profile-es+)
                            (sdl:sdl-gl-set-attribute sdl:+sdl-gl-context-major-version+ 3)
                            (sdl:sdl-gl-set-attribute sdl:+sdl-gl-context-minor-version+ 0)
                            (sdl:sdl-gl-set-attribute sdl:+sdl-gl-stencil-size+ 8))
                 (error "SDL_GL_SetAttribute: ~A" (sdl:sdl-get-error)))
               (let ((window (sdl:sdl-create-window
                              "cl-stack-impeller test" width height
                              (logior sdl:+sdl-window-hidden+ sdl:+sdl-window-opengl+))))
                 (when (cffi:null-pointer-p window)
                   (error "SDL_CreateWindow: ~A" (sdl:sdl-get-error)))
                 (unwind-protect
                      (let ((context (sdl:sdl-gl-create-context window)))
                        (when (cffi:null-pointer-p context)
                          (error "SDL_GL_CreateContext (OpenGL ES 3.0): ~A" (sdl:sdl-get-error)))
                        (unwind-protect
                             (progn
                               (unless (sdl:sdl-gl-make-current window context)
                                 (error "SDL_GL_MakeCurrent: ~A" (sdl:sdl-get-error)))
                               (funcall function window))
                          (sdl:sdl-gl-destroy-context context)))
                   (sdl:sdl-destroy-window window))))
          (sdl3:close-sdl3)))))))
