(in-package #:cl-stack-impeller)

;;; A framebuffer the caller owns, for Impeller to draw into and Lisp to read back.
;;; Its GL functions are resolved together, before any GL object is made, and kept
;;; with it.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defparameter *gl-functions*
    '("glGenFramebuffers" "glGenTextures" "glGenRenderbuffers"
      "glBindFramebuffer" "glBindTexture" "glBindRenderbuffer"
      "glTexImage2D" "glTexParameteri" "glRenderbufferStorage"
      "glFramebufferTexture2D" "glFramebufferRenderbuffer" "glCheckFramebufferStatus"
      "glReadPixels"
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

(defstruct (framebuffer (:constructor %make-framebuffer (name width height texture renderbuffer functions))
                        (:copier nil)
                        (:predicate nil))
  "An RGBA8 texture and a depth and stencil renderbuffer in a GL framebuffer object."
  (name 0 :type (unsigned-byte 32) :read-only t)
  (width 0 :type (signed-byte 32) :read-only t)
  (height 0 :type (signed-byte 32) :read-only t)
  (texture 0 :type (unsigned-byte 32) :read-only t)
  (renderbuffer 0 :type (unsigned-byte 32) :read-only t)
  (functions #() :type simple-vector :read-only t)
  (live-p t))

(defmethod print-object ((framebuffer framebuffer) stream)
  (print-unreadable-object (framebuffer stream :type t)
    (format stream "~D ~Dx~D~:[ destroyed~;~]"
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

(defun make-framebuffer (resolver width height)
  "A FRAMEBUFFER of WIDTH by HEIGHT pixels on the current OpenGL ES 3 context, left
bound to GL_FRAMEBUFFER; texture 0 and renderbuffer 0 are bound afterwards.
RESOLVER is as for MAKE-OPENGL-ES-CONTEXT and is not called again later. A GL
function it does not have is IMPELLER-CALL-ERROR before any GL object is made; so is
an incomplete framebuffer (glCheckFramebufferStatus), whose objects are deleted."
  (check-type width (integer 1 #x7FFFFFFF))
  (check-type height (integer 1 #x7FFFFFFF))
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
          (%make-framebuffer name width height texture renderbuffer functions))))))

(defun bind-framebuffer (framebuffer)
  "Bind FRAMEBUFFER to GL_FRAMEBUFFER."
  (with-impeller-float-traps
    (gl (framebuffer-functions framebuffer) "glBindFramebuffer"
        :unsigned-int +gl-framebuffer+ :unsigned-int (framebuffer-name framebuffer) :void))
  (values))

(defun unbind-framebuffer (framebuffer)
  "Bind framebuffer 0, the window's, to GL_FRAMEBUFFER."
  (with-impeller-float-traps
    (gl (framebuffer-functions framebuffer) "glBindFramebuffer"
        :unsigned-int +gl-framebuffer+ :unsigned-int 0 :void))
  (values))

(defun read-framebuffer (framebuffer)
  "The pixels of FRAMEBUFFER, which is left bound: a fresh array of octets of the
dimensions (HEIGHT WIDTH 4), row 0 the top of the picture, channels red, green, blue,
alpha."
  (bind-framebuffer framebuffer)
  (let* ((width (framebuffer-width framebuffer))
         (height (framebuffer-height framebuffer))
         (stride (* 4 width))
         (rows (cffi:make-shareable-byte-vector (* stride height)))
         (pixels (make-array (list height width 4) :element-type '(unsigned-byte 8))))
    (declare (type (simple-array (unsigned-byte 8) (*)) rows)
             (type (simple-array (unsigned-byte 8) (* * *)) pixels))
    ;; Rows of whole RGBA pixels have GL's default pack alignment of 4.
    (cffi:with-pointer-to-vector-data (pointer rows)
      (with-impeller-float-traps
        (gl (framebuffer-functions framebuffer) "glReadPixels"
            :int 0 :int 0 :int width :int height
            :unsigned-int +gl-rgba+ :unsigned-int +gl-unsigned-byte+ :pointer pointer :void)))
    ;; GL gives the bottom row first.
    (dotimes (row height pixels)
      (let ((from (* stride (- height row 1)))
            (to (* stride row)))
        (dotimes (offset stride)
          (setf (row-major-aref pixels (+ to offset)) (aref rows (+ from offset))))))))

(defun destroy-framebuffer (framebuffer)
  "Delete the GL objects of FRAMEBUFFER, while the GL context that made it is
current: T. NIL when it is destroyed already."
  (when (framebuffer-live-p framebuffer)
    (setf (framebuffer-live-p framebuffer) nil)
    (with-impeller-float-traps
      (delete-objects (framebuffer-functions framebuffer)
                      (framebuffer-name framebuffer)
                      (framebuffer-texture framebuffer)
                      (framebuffer-renderbuffer framebuffer)))
    t))
