(in-package #:cl-stack-impeller)

;;; A target the caller owns, for Impeller to draw into and Lisp to read back: what both
;;; graphics interfaces share, and the one of OpenGL ES, a framebuffer object. Its GL
;;; functions are resolved together, before any GL object is made, and kept with it. The
;;; one of Metal is in "metal"; MAKE-FRAMEBUFFER, which makes either, in "graphics".

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defparameter *gl-functions*
    '("glGenFramebuffers" "glGenTextures" "glGenRenderbuffers"
      "glBindFramebuffer" "glBindTexture" "glBindRenderbuffer"
      "glTexImage2D" "glTexParameteri" "glRenderbufferStorage"
      "glFramebufferTexture2D" "glFramebufferRenderbuffer" "glCheckFramebufferStatus"
      "glReadPixels" "glGetError" "glGetIntegerv" "glPixelStorei" "glBindBuffer"
      "glDeleteFramebuffers" "glDeleteTextures" "glDeleteRenderbuffers")
    "The GL functions of a framebuffer, in the order of its FUNCTIONS vector."))

(defconstant +gl-texture-2d+ #x0DE1)
(defconstant +gl-unsigned-byte+ #x1401)
(defconstant +gl-rgba+ #x1908)
(defconstant +gl-linear+ #x2601)
(defconstant +gl-texture-mag-filter+ #x2800)
(defconstant +gl-texture-min-filter+ #x2801)
(defconstant +gl-rgba8+ #x8058)
(defconstant +gl-depth24-stencil8+ #x88F0)
(defconstant +gl-framebuffer-complete+ #x8CD5)
(defconstant +gl-color-attachment0+ #x8CE0)
(defconstant +gl-depth-attachment+ #x8D00)
(defconstant +gl-stencil-attachment+ #x8D20)
(defconstant +gl-framebuffer+ #x8D40)
(defconstant +gl-renderbuffer+ #x8D41)

(defconstant +gl-no-error+ 0)

(defconstant +gl-pixel-pack-buffer+ #x88EB)

(defconstant +gl-pixel-pack-buffer-binding+ #x88ED)

(defparameter *pack-parameters*
  '((#x0D05 . 4) (#x0D02 . 0) (#x0D03 . 0) (#x0D04 . 0))
  "The pixel-pack parameters of OpenGL ES 3.0 (GL_PACK_ALIGNMENT, GL_PACK_ROW_LENGTH,
GL_PACK_SKIP_ROWS, GL_PACK_SKIP_PIXELS), each with its default. With the defaults
and no pack buffer, glReadPixels writes rows of whole RGBA pixels with no gaps.")

(defstruct (framebuffer (:constructor nil) (:copier nil))
  "A picture of WIDTH by HEIGHT pixels to draw into and to read back."
  ;; The GL framebuffer object's; Metal has none.
  (name nil :type (or null (unsigned-byte 32)) :read-only t)
  (width 0 :type (signed-byte 32) :read-only t)
  (height 0 :type (signed-byte 32) :read-only t)
  (live-p t))

(defgeneric draw-to-framebuffer (context framebuffer display-list)
  (:documentation "Draw DISPLAY-LIST with CONTEXT into the live FRAMEBUFFER."))

(defgeneric framebuffer-pixels (framebuffer)
  (:documentation "READ-FRAMEBUFFER of a live FRAMEBUFFER."))

(defgeneric delete-framebuffer (framebuffer)
  (:documentation "Release what the graphics interface holds for FRAMEBUFFER."))

(defgeneric bind-framebuffer (framebuffer)
  (:documentation "Bind FRAMEBUFFER to GL_FRAMEBUFFER. A destroyed one is
IMPELLER-FRAMEBUFFER-DESTROYED. One of Metal, which has nothing to bind, is
IMPELLER-CALL-ERROR: DRAW-DISPLAY-LIST draws into either."))

(defgeneric unbind-framebuffer (framebuffer)
  (:documentation "Bind framebuffer 0, the window's, to GL_FRAMEBUFFER. FRAMEBUFFER, which only
lends its GL functions, may be destroyed. For one of Metal there is nothing to do."))

(defstruct (gl-framebuffer
            (:include framebuffer)
            (:constructor %make-gl-framebuffer (name width height texture renderbuffer functions))
            (:copier nil)
            (:predicate nil))
  "An RGBA8 texture and a depth and stencil renderbuffer in a GL framebuffer object."
  (texture 0 :type (unsigned-byte 32) :read-only t)
  (renderbuffer 0 :type (unsigned-byte 32) :read-only t)
  (functions #() :type simple-vector :read-only t))

(defmethod print-object ((framebuffer framebuffer) stream)
  (print-unreadable-object (framebuffer stream :type t)
    (format stream "~@[~D ~]~Dx~D~:[ destroyed~;~]"
            (framebuffer-name framebuffer)
            (framebuffer-width framebuffer)
            (framebuffer-height framebuffer)
            (framebuffer-live-p framebuffer))))

(defun resolve-gl-functions (resolver)
  "The addresses of *GL-FUNCTIONS*. One RESOLVER does not have is IMPELLER-CALL-ERROR."
  (map 'simple-vector
       (lambda (name)
         (or (resolved-address resolver name)
             (error 'impeller-call-error :function name)))
       *gl-functions*))

(defmacro gl (functions name &rest types-and-values)
  "Call the GL function NAME, a literal string, of the vector FUNCTIONS, with the
rest as CFFI:FOREIGN-FUNCALL-POINTER takes it. A NAME that is not resolved with the
others is an error when the macro is expanded."
  `(cffi:foreign-funcall-pointer
    (svref ,functions ,(or (position name *gl-functions* :test #'equal)
                           (error "~S is not in *GL-FUNCTIONS*." name)))
    () ,@types-and-values))

(defun delete-objects (functions name texture renderbuffer)
  (cffi:with-foreign-object (object :unsigned-int)
    (setf (cffi:mem-ref object :unsigned-int) name)
    (gl functions "glDeleteFramebuffers" :int 1 :pointer object :void)
    (setf (cffi:mem-ref object :unsigned-int) texture)
    (gl functions "glDeleteTextures" :int 1 :pointer object :void)
    (setf (cffi:mem-ref object :unsigned-int) renderbuffer)
    (gl functions "glDeleteRenderbuffers" :int 1 :pointer object :void)))

(defun make-gl-framebuffer (resolver width height)
  "MAKE-FRAMEBUFFER on OpenGL ES. A GL function RESOLVER does not have is
IMPELLER-CALL-ERROR before any GL object is made; so is an incomplete framebuffer
(glCheckFramebufferStatus), whose objects are deleted."
  (let ((functions (resolve-gl-functions resolver)))
    (with-impeller-float-traps
      (cffi:with-foreign-objects ((name :unsigned-int) (texture :unsigned-int)
                                  (renderbuffer :unsigned-int))
        (gl functions "glGenFramebuffers" :int 1 :pointer name :void)
        (gl functions "glGenTextures" :int 1 :pointer texture :void)
        (gl functions "glGenRenderbuffers" :int 1 :pointer renderbuffer :void)
        (let ((name (cffi:mem-ref name :unsigned-int))
              (texture (cffi:mem-ref texture :unsigned-int))
              (renderbuffer (cffi:mem-ref renderbuffer :unsigned-int)))
          (gl functions "glBindTexture" :unsigned-int +gl-texture-2d+ :unsigned-int texture :void)
          (gl functions "glTexImage2D" :unsigned-int +gl-texture-2d+ :int 0 :int +gl-rgba8+
              :int width :int height :int 0 :unsigned-int +gl-rgba+
              :unsigned-int +gl-unsigned-byte+ :pointer (cffi:null-pointer) :void)
          (gl functions "glTexParameteri" :unsigned-int +gl-texture-2d+
              :unsigned-int +gl-texture-min-filter+ :int +gl-linear+ :void)
          (gl functions "glTexParameteri" :unsigned-int +gl-texture-2d+
              :unsigned-int +gl-texture-mag-filter+ :int +gl-linear+ :void)
          (gl functions "glBindTexture" :unsigned-int +gl-texture-2d+ :unsigned-int 0 :void)
          (gl functions "glBindRenderbuffer" :unsigned-int +gl-renderbuffer+
              :unsigned-int renderbuffer :void)
          (gl functions "glRenderbufferStorage" :unsigned-int +gl-renderbuffer+
              :unsigned-int +gl-depth24-stencil8+ :int width :int height :void)
          (gl functions "glBindRenderbuffer" :unsigned-int +gl-renderbuffer+ :unsigned-int 0 :void)
          (gl functions "glBindFramebuffer" :unsigned-int +gl-framebuffer+ :unsigned-int name :void)
          (gl functions "glFramebufferTexture2D" :unsigned-int +gl-framebuffer+
              :unsigned-int +gl-color-attachment0+ :unsigned-int +gl-texture-2d+
              :unsigned-int texture :int 0 :void)
          ;; Two attachments of one renderbuffer: Impeller clips with the stencil.
          (gl functions "glFramebufferRenderbuffer" :unsigned-int +gl-framebuffer+
              :unsigned-int +gl-depth-attachment+ :unsigned-int +gl-renderbuffer+
              :unsigned-int renderbuffer :void)
          (gl functions "glFramebufferRenderbuffer" :unsigned-int +gl-framebuffer+
              :unsigned-int +gl-stencil-attachment+ :unsigned-int +gl-renderbuffer+
              :unsigned-int renderbuffer :void)
          (unless (= +gl-framebuffer-complete+
                     (gl functions "glCheckFramebufferStatus" :unsigned-int +gl-framebuffer+
                         :unsigned-int))
            (delete-objects functions name texture renderbuffer)
            (error 'impeller-call-error :function "glCheckFramebufferStatus"))
          (%make-gl-framebuffer name width height texture renderbuffer functions))))))

(defun check-live (framebuffer)
  "Signal IMPELLER-FRAMEBUFFER-DESTROYED when FRAMEBUFFER is destroyed. OpenGL ES
would make a new, empty object of the old name when it is bound."
  (unless (framebuffer-live-p framebuffer)
    (error 'impeller-framebuffer-destroyed :framebuffer framebuffer)))

(defmethod bind-framebuffer ((framebuffer gl-framebuffer))
  (check-live framebuffer)
  (with-impeller-float-traps
    (gl (gl-framebuffer-functions framebuffer) "glBindFramebuffer"
        :unsigned-int +gl-framebuffer+ :unsigned-int (framebuffer-name framebuffer) :void))
  (values))

(defmethod unbind-framebuffer ((framebuffer gl-framebuffer))
  (with-impeller-float-traps
    (gl (gl-framebuffer-functions framebuffer) "glBindFramebuffer"
        :unsigned-int +gl-framebuffer+ :unsigned-int 0 :void))
  (values))

(defun clear-gl-errors (functions)
  "Take the errors earlier GL calls left. Bounded: a lost context may never run out of
them."
  (loop repeat 16
        until (= +gl-no-error+ (gl functions "glGetError" :unsigned-int))))

(defun call-with-default-pack-state (functions function)
  "Call FUNCTION with GL's default pixel-pack state and no pack buffer, and put back
what was set."
  (flet ((value (parameter)
           (cffi:with-foreign-object (value :int)
             (setf (cffi:mem-ref value :int) 0)
             (gl functions "glGetIntegerv" :unsigned-int parameter :pointer value :void)
             (cffi:mem-ref value :int)))
         (store (parameter value)
           (gl functions "glPixelStorei" :unsigned-int parameter :int value :void))
         (bind (buffer)
           (gl functions "glBindBuffer" :unsigned-int +gl-pixel-pack-buffer+
                                        :unsigned-int buffer :void)))
    (let ((buffer (value +gl-pixel-pack-buffer-binding+))
          (values (loop for (parameter) in *pack-parameters* collect (value parameter))))
      (unwind-protect
           (progn
             (bind 0)
             (loop for (parameter . default) in *pack-parameters*
                   do (store parameter default))
             (funcall function))
        (loop for (parameter) in *pack-parameters*
              for value in values
              do (store parameter value))
        (bind buffer)))))

(defun read-framebuffer (framebuffer)
  "The pixels of FRAMEBUFFER: a fresh array of octets of the dimensions (HEIGHT WIDTH 4),
row 0 the top of the picture, channels red, green, blue, alpha. It waits until what was
drawn is finished. A destroyed FRAMEBUFFER is IMPELLER-FRAMEBUFFER-DESTROYED.
Of OpenGL ES: FRAMEBUFFER is left bound. The pixel-pack state of the GL context does not
matter and is kept. A read that GL refuses is IMPELLER-CALL-ERROR (glReadPixels); to tell,
the function takes the errors earlier GL calls left for glGetError.
Of Metal: transparent before the first drawing."
  (check-live framebuffer)
  (framebuffer-pixels framebuffer))

(defmethod framebuffer-pixels ((framebuffer gl-framebuffer))
  (let* ((functions (gl-framebuffer-functions framebuffer))
         (width (framebuffer-width framebuffer))
         (height (framebuffer-height framebuffer))
         (stride (* 4 width))
         (rows (cffi:make-shareable-byte-vector (* stride height)))
         (pixels (make-array (list height width 4) :element-type '(unsigned-byte 8))))
    (declare (type (simple-array (unsigned-byte 8) (*)) rows)
             (type (simple-array (unsigned-byte 8) (* * *)) pixels))
    (with-impeller-float-traps
      (clear-gl-errors functions)
      (bind-framebuffer framebuffer)
      (call-with-default-pack-state
       functions
       (lambda ()
         (cffi:with-pointer-to-vector-data (pointer rows)
           (gl functions "glReadPixels"
               :int 0 :int 0 :int width :int height
               :unsigned-int +gl-rgba+ :unsigned-int +gl-unsigned-byte+ :pointer pointer :void))
         (unless (= +gl-no-error+ (gl functions "glGetError" :unsigned-int))
           (error 'impeller-call-error :function "glReadPixels")))))
    ;; GL gives the bottom row first.
    (dotimes (row height pixels)
      (let ((from (* stride (- height row 1)))
            (to (* stride row)))
        (dotimes (offset stride)
          (setf (row-major-aref pixels (+ to offset)) (aref rows (+ from offset))))))))

(defun destroy-framebuffer (framebuffer)
  "Delete what FRAMEBUFFER holds, for OpenGL ES while the GL context that made it is
current: T. NIL when it is destroyed already."
  (when (framebuffer-live-p framebuffer)
    (setf (framebuffer-live-p framebuffer) nil)
    (delete-framebuffer framebuffer)
    t))

(defmethod delete-framebuffer ((framebuffer gl-framebuffer))
  (with-impeller-float-traps
    (delete-objects (gl-framebuffer-functions framebuffer)
                    (framebuffer-name framebuffer)
                    (gl-framebuffer-texture framebuffer)
                    (gl-framebuffer-renderbuffer framebuffer))))

(defconstant +highest-framebuffer-name+ 4096
  "How far the framebuffer names are searched. GL cannot be asked for the names in use; a
driver gives them out from 1.")

(defun gl-function (resolver name)
  "The address of the GL function NAME, or IMPELLER-CALL-ERROR when RESOLVER has none."
  (or (resolved-address resolver name)
      (error 'impeller-call-error :function name)))

(defun live-framebuffer-names (resolver)
  "The names the current GL context has framebuffers for, in ascending order."
  (let ((framebuffer-p (gl-function resolver "glIsFramebuffer")))
    (with-impeller-float-traps
      (loop for name from 1 to +highest-framebuffer-name+
            when (plusp (cffi:foreign-funcall-pointer framebuffer-p () :unsigned-int name :uint8))
              collect name))))

(defun delete-leftover-framebuffers (resolver &key keep)
  "Delete the framebuffers of the current GL context whose names are not in the list KEEP.
Returns how many. For the end of a session: after the Impeller context is released and before
the GL context is destroyed. Impeller keeps the framebuffer of a layer when its context is
released, and a driver can end the process on it when the GL context goes. RESOLVER as in
MAKE-OPENGL-ES-CONTEXT; a function it does not have is IMPELLER-CALL-ERROR."
  (let ((delete (gl-function resolver "glDeleteFramebuffers"))
        (names (set-difference (live-framebuffer-names resolver) keep)))
    (cffi:with-foreign-object (object :unsigned-int)
      (with-impeller-float-traps
        (dolist (name names)
          (setf (cffi:mem-ref object :unsigned-int) name)
          (cffi:foreign-funcall-pointer delete () :int 1 :pointer object :void))))
    (length names)))

(defun call-with-opengl-es-context (function resolver)
  "Call FUNCTION as WITH-OPENGL-ES-CONTEXT runs its body."
  (let ((keep (live-framebuffer-names resolver)))
    (unwind-protect
         (with-impeller-handles ((context :context (make-opengl-es-context resolver)))
           (funcall function context))
      (delete-leftover-framebuffers resolver :keep keep))))

(defmacro with-opengl-es-context ((variable resolver) &body body)
  "Run BODY with VARIABLE bound to the Impeller context MAKE-OPENGL-ES-CONTEXT makes with
RESOLVER. On every way out the context is released and then every framebuffer made since is
deleted: those Impeller leaves behind, and any BODY made and did not destroy. The GL context
can then be destroyed. BODY releases every other Impeller object it made."
  `(call-with-opengl-es-context (lambda (,variable) ,@body) ,resolver))
