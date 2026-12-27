(in-package #:cl-stack-impeller)

;;; One set of names for both graphics interfaces. GRAPHICS says which: a resolver, a
;;; function of an OpenGL ES function's name that returns its address, or :METAL. Only the
;;; code that makes a context or a target needs to know.

(deftype graphics ()
  "A resolver of OpenGL ES functions, or :METAL."
  '(or function (eql :metal) (and symbol (not null) (not keyword))))

(defun make-impeller-context (graphics)
  "An ImpellerContext the caller releases (type :CONTEXT of WITH-IMPELLER-HANDLES).
GRAPHICS is a resolver for the OpenGL ES context that is current, as
MAKE-OPENGL-ES-CONTEXT takes it, or :METAL for the system's Metal device, which is
IMPELLER-METAL-UNAVAILABLE where there is no Metal. No context: IMPELLER-CALL-ERROR."
  (check-type graphics graphics)
  (if (eq graphics :metal)
      (make-metal-context)
      (make-opengl-es-context graphics)))

(defun call-with-impeller-context (function graphics)
  "Call FUNCTION as WITH-IMPELLER-CONTEXT runs its body."
  (check-type graphics graphics)
  (if (eq graphics :metal)
      (let ((context (make-metal-context)))
        (unwind-protect (funcall function context)
          (with-metal-calls (cl-stack-impeller.ffi:impeller-context-release context))))
      (call-with-opengl-es-context function graphics)))

(defmacro with-impeller-context ((variable graphics) &body body)
  "Run BODY with VARIABLE bound to the context MAKE-IMPELLER-CONTEXT makes for GRAPHICS, and
release it on every way out; for OpenGL ES as WITH-OPENGL-ES-CONTEXT does. BODY releases
every other Impeller object it made."
  `(call-with-impeller-context (lambda (,variable) ,@body) ,graphics))

(defun make-framebuffer (graphics width height)
  "A FRAMEBUFFER of WIDTH by HEIGHT pixels to draw into with DRAW-DISPLAY-LIST and read with
READ-FRAMEBUFFER; DESTROY-FRAMEBUFFER ends it. One that cannot be made is
IMPELLER-CALL-ERROR, and nothing of it is left.
GRAPHICS is as for MAKE-IMPELLER-CONTEXT. A resolver: a framebuffer object on the current
OpenGL ES 3 context, left bound to GL_FRAMEBUFFER; texture 0 and renderbuffer 0 are bound
afterwards, and the resolver is not called again later. :METAL: a Metal layer that belongs
to no window; IMPELLER-METAL-UNAVAILABLE where there is no Metal."
  (check-type graphics graphics)
  (check-type width (integer 1 #x7FFFFFFF))
  (check-type height (integer 1 #x7FFFFFFF))
  (if (eq graphics :metal)
      (make-metal-framebuffer width height)
      (make-gl-framebuffer graphics width height)))

(defun draw-to-gl-name (context name display-list width height)
  "Draw DISPLAY-LIST into the GL framebuffer NAME of WIDTH by HEIGHT pixels."
  (with-impeller-float-traps
    (cffi:with-foreign-object (size '(:struct cl-stack-impeller.ffi:impeller-i-size))
      (setf (cffi:foreign-slot-value size '(:struct cl-stack-impeller.ffi:impeller-i-size) :width)
            width
            (cffi:foreign-slot-value size '(:struct cl-stack-impeller.ffi:impeller-i-size) :height)
            height)
      (with-impeller-handles
          ((surface :surface (cl-stack-impeller.ffi:impeller-surface-create-wrapped-fbo-new
                              context name
                              cl-stack-impeller.ffi:+impeller-pixel-format-rgba8888+ size)))
        (unless (cl-stack-impeller.ffi:impeller-surface-draw-display-list surface display-list)
          (error 'impeller-call-error :function "ImpellerSurfaceDrawDisplayList"))))))

(defmethod draw-to-framebuffer (context (framebuffer gl-framebuffer) display-list)
  (draw-to-gl-name context (framebuffer-name framebuffer) display-list
                   (framebuffer-width framebuffer) (framebuffer-height framebuffer)))

(defun draw-display-list (context target display-list &key width height)
  "Draw DISPLAY-LIST with CONTEXT to TARGET, whose earlier picture is gone. T, or NIL when
TARGET is a Metal layer that had no drawable: nothing was drawn, and the next frame may be.
TARGET is one of:
- a FRAMEBUFFER, made for the graphics interface of CONTEXT. A destroyed one is
  IMPELLER-FRAMEBUFFER-DESTROYED;
- the name of a GL framebuffer, an integer (0 is the window's), of WIDTH by HEIGHT pixels.
  Swapping the window's buffers is the caller's;
- a CAMetalLayer, a foreign pointer, such as a window library gives for its window. Its
  drawables get the size WIDTH by HEIGHT pixels and the picture is presented. A layer
  whose window is hidden or covered may have no drawable: the system then waits up to a
  second. A null pointer is IMPELLER-NULL-ARGUMENT.
A drawing Impeller refuses is IMPELLER-CALL-ERROR."
  (check-type target (or framebuffer (unsigned-byte 32) cffi:foreign-pointer))
  (cond ((framebuffer-p target)
         (check-live target)
         (draw-to-framebuffer context target display-list)
         t)
        (t
         (check-type width (integer 1 #x7FFFFFFF))
         (check-type height (integer 1 #x7FFFFFFF))
         (cond ((integerp target)
                (draw-to-gl-name context target display-list width height)
                t)
               ((cffi:null-pointer-p target)
                (error 'impeller-null-argument
                       :function "ImpellerSurfaceCreateWrappedMetalDrawableNew"
                       :parameter "target"))
               (t (draw-to-metal-layer context target display-list width height))))))
