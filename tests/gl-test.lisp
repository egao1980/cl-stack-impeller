(in-package #:cl-stack-impeller/tests)

;;; The two helpers that need a current OpenGL ES context: an Impeller context
;;; from a Lisp resolver, and the framebuffer the backend owns. The window and
;;; the GL context come from cl-stack-sdl3; every call of a test is on the
;;; thread that runs it. These tests are never skipped: a window or a context
;;; that cannot be made fails them.

(deftest-gl an-opengl-es-context-from-a-lisp-resolver
  (call-with-gl-window
   64 48
   (lambda (window)
     (declare (ignore window))
     (let ((names '()) (others '()))
       (impeller:with-impeller-handles
           ((context :context (impeller:make-opengl-es-context
                               (lambda (name) (push name names) (resolve name)))))
         (ok (and (cffi:pointerp context) (not (cffi:null-pointer-p context)))
             "make-opengl-es-context gives an Impeller context")
         (ok (> (length names) 50) "Impeller asked the resolver for its GL functions")
         (ok (every #'stringp names) "by name, as Lisp strings")
         (dolist (name '("glGetError" "glGetString" "glBindFramebuffer" "glReadPixels"))
           (ok (member name names :test #'equal) (format nil "~A among them" name)))
         (let ((asked (length names)))
           (impeller:with-impeller-handles
               ((second :context (impeller:make-opengl-es-context
                                  (lambda (name) (push name others) (resolve name)))))
             (ok (not (cffi:pointer-eq context second)) "a second context is another object")
             (ok (= asked (length names)) "its questions do not go to the first resolver")
             (ok (equal (reverse names) (reverse others)) "they go to its own, and are the same")))
         (cffi:with-foreign-object (info '(:struct ffi:impeller-context-vulkan-info))
           (ok (eq nil (ffi:impeller-context-get-vulkan-info context info))
               "a C bool result that is false reads as NIL: this is no Vulkan context")))
       (flet ((refused (resolver)
                (handler-case (progn (setf *sink* (impeller:make-opengl-es-context resolver)) nil)
                  (impeller:impeller-call-error (condition) condition))))
         (let* ((asked 0)
                (condition (refused (lambda (name)
                                      (declare (ignore name))
                                      (incf asked)
                                      (cffi:null-pointer)))))
           (ok (typep condition 'impeller:impeller-call-error)
               "a resolver that knows no function: no context, and that is impeller-call-error")
           (ok (plusp asked) "it was asked")
           (when (typep condition 'impeller:impeller-call-error)
             (ok (equal "ImpellerContextCreateOpenGLESNew"
                        (impeller:impeller-call-error-function condition)))))
         (ok (typep (refused (constantly nil)) 'impeller:impeller-call-error)
             "NIL from the resolver is the null pointer"))
       (ok (= +gl-no-error+ (gl-error)) "no GL error is left")))))

(deftest-gl the-owned-framebuffer
  (call-with-gl-window
   64 48
   (lambda (window)
     (declare (ignore window))
     (let* ((names '())
            (framebuffer (impeller:make-framebuffer
                          (lambda (name) (push name names) (resolve name)) 40 30))
            (asked (length names))
            (name (impeller:framebuffer-name framebuffer)))
       (unwind-protect
            (progn
              (ok (typep framebuffer 'impeller:framebuffer))
              (ok (equal '(40 30) (list (impeller:framebuffer-width framebuffer)
                                        (impeller:framebuffer-height framebuffer))))
              (ok (and (integerp name) (plusp name)) "its name is the GL framebuffer object")
              (ok (< 5 asked 30) "about ten GL functions were asked of the resolver")
              (ok (every #'stringp names))
              (dolist (function '("glGenFramebuffers" "glCheckFramebufferStatus" "glReadPixels"))
                (ok (member function names :test #'equal) (format nil "~A among them" function)))
              (ok (eql name (gl-integer +gl-framebuffer-binding+)) "make-framebuffer leaves it bound")
              (ok (eql +gl-framebuffer-complete+
                       (gl "glCheckFramebufferStatus" :unsigned-int +gl-framebuffer+ :unsigned-int))
                  "it is complete")
              (ok (eql +gl-texture+
                       (gl-attachment +gl-color-attachment0+ +gl-framebuffer-attachment-object-type+))
                  "its colour attachment is a texture")
              (ok (equal '(8 8)
                         (list (gl-attachment +gl-color-attachment0+ +gl-framebuffer-attachment-red-size+)
                               (gl-attachment +gl-color-attachment0+
                                              +gl-framebuffer-attachment-alpha-size+)))
                  "of 8 bits a channel, with alpha")
              (ok (eql +gl-renderbuffer+
                       (gl-attachment +gl-depth-attachment+ +gl-framebuffer-attachment-object-type+))
                  "it has a depth attachment, a renderbuffer")
              (ok (eql +gl-renderbuffer+
                       (gl-attachment +gl-stencil-attachment+ +gl-framebuffer-attachment-object-type+))
                  "and a stencil attachment")
              (ok (eql (gl-attachment +gl-depth-attachment+ +gl-framebuffer-attachment-object-name+)
                       (gl-attachment +gl-stencil-attachment+ +gl-framebuffer-attachment-object-name+))
                  "the same renderbuffer for both")
              (ok (equal '(24 8)
                         (list (gl-attachment +gl-depth-attachment+
                                              +gl-framebuffer-attachment-depth-size+)
                               (gl-attachment +gl-stencil-attachment+
                                              +gl-framebuffer-attachment-stencil-size+)))
                  "24 bits of depth and 8 of stencil")
              (impeller:unbind-framebuffer framebuffer)
              (ok (eql 0 (gl-integer +gl-framebuffer-binding+))
                  "unbind-framebuffer binds the window's framebuffer")
              (impeller:bind-framebuffer framebuffer)
              (ok (eql name (gl-integer +gl-framebuffer-binding+)) "bind-framebuffer binds it")
              ;; Painted with GL itself, whose origin is the bottom left corner:
              ;; a box of 10 by 5 there is the last five rows of the picture.
              (gl-clear 0.2 0.4 0.6 1.0)
              (gl-clear 1.0 0.0 0.0 1.0 '(0 0 10 5))
              (impeller:unbind-framebuffer framebuffer)
              (let ((pixels (impeller:read-framebuffer framebuffer)))
                (ok (equal '(30 40 4) (array-dimensions pixels)) "read back: rows, columns, RGBA")
                (ok (typep pixels '(simple-array (unsigned-byte 8) (30 40 4))) "an array of octets")
                (ok (equal '(51 102 153 255) (pixel pixels 0 0)) "row 0 is the top: the clear colour, in RGBA order")
                (ok (equal '(255 0 0 255) (pixel pixels 29 0)) "GL's bottom left is the last row, first column")
                (ok (equal '(255 0 0 255) (pixel pixels 25 9)) "the box is 5 rows by 10 columns")
                (ok (equal '(51 102 153 255) (pixel pixels 24 9)))
                (ok (equal '(51 102 153 255) (pixel pixels 25 10)))
                (ok (eql 50 (count-pixels (lambda (pixels row column)
                                            (equal '(255 0 0 255) (pixel pixels row column)))
                                          pixels))
                    "and nothing else is red")
                (ok (eql name (gl-integer +gl-framebuffer-binding+))
                    "read-framebuffer binds the framebuffer it reads")
                (let ((again (impeller:read-framebuffer framebuffer)))
                  (ok (not (eq pixels again)) "a fresh array each time")
                  (ok (equalp pixels again))))
              (ok (= asked (length names))
                  "the functions were resolved when the framebuffer was made, and not again")
              (let ((other (impeller:make-framebuffer #'resolve 8 8)))
                (ok (/= name (impeller:framebuffer-name other)) "a second framebuffer is another object")
                (ok (equal '(8 8 4) (array-dimensions (impeller:read-framebuffer other))))
                (ok (eq t (impeller:destroy-framebuffer other))))
              (ok (= +gl-no-error+ (gl-error)) "no GL error is left"))
         (ok (eq t (impeller:destroy-framebuffer framebuffer)) "destroy-framebuffer: T the first time")
         (ok (eq nil (impeller:destroy-framebuffer framebuffer)) "NIL when it is destroyed already")
         (ok (not (gl "glIsFramebuffer" :unsigned-int name (:boolean :uint8)))
             "the GL framebuffer object is gone")
         (ok (= +gl-no-error+ (gl-error))))))))

(deftest-gl one-set-of-names-draws-on-opengl-es-too
  (let ((boxes '((0 0 37 23 (255 255 255 255)) (3 2 10 5 (255 0 102 255)) (30 20 7 3 (0 51 204 255)))))
    (call-with-gl-window
     37 23
     (lambda (window)
       (declare (ignore window))
       (impeller:with-impeller-context (context #'resolve)
         (let ((framebuffer (impeller:make-framebuffer #'resolve 37 23)))
           (with-boxes (display-list boxes)
             (ok (eq t (impeller:draw-display-list context framebuffer display-list)))
             (ok (equalp (picture-of 37 23 boxes) (impeller:read-framebuffer framebuffer))
                 "a framebuffer: the picture Metal gives")
             (ok (eq t (impeller:draw-display-list context 0 display-list :width 37 :height 23))
                 "the window's framebuffer, by its name")
             (impeller:destroy-framebuffer framebuffer)
             (ok (signals (impeller:draw-display-list context framebuffer display-list)
                          'impeller:impeller-framebuffer-destroyed)))
           (ok (= +gl-no-error+ (gl-error)))))
       (ok (null (live-framebuffers)) "nothing is left when the context is released")))))

(deftest-gl a-framebuffer-that-cannot-be-made-is-a-call-error
  (call-with-gl-window
   64 48
   (lambda (window)
     (declare (ignore window))
     (flet ((refused (resolver)
              (handler-case
                  (let ((framebuffer (impeller:make-framebuffer resolver 8 8)))
                    (impeller:destroy-framebuffer framebuffer)
                    nil)
                (impeller:impeller-call-error (condition) condition))))
       (ok (null (refused #'resolve)) "with the whole resolver a framebuffer is made")
       (let ((condition (refused (lambda (name)
                                   (if (string= name "glReadPixels")
                                       (cffi:null-pointer)
                                       (resolve name))))))
         (ok (typep condition 'impeller:impeller-call-error)
             "a GL function the resolver does not know is impeller-call-error, when the framebuffer is made")
         (when (typep condition 'impeller:impeller-call-error)
           (ok (equal "glReadPixels" (impeller:impeller-call-error-function condition))
               "and names the function")))
       (let ((condition (refused (lambda (name)
                                   (and (string/= name "glCheckFramebufferStatus") (resolve name))))))
         (ok (typep condition 'impeller:impeller-call-error) "NIL from the resolver is the null pointer")
         (when (typep condition 'impeller:impeller-call-error)
           (ok (equal "glCheckFramebufferStatus" (impeller:impeller-call-error-function condition))))))
     (ok (= +gl-no-error+ (gl-error)) "no GL error is left"))))
