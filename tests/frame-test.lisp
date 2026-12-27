(in-package #:cl-stack-impeller/tests)

;;; The frame of the UI1 acceptance row: a hidden SDL window with an OpenGL ES
;;; 3.0 context, an Impeller context on it, a display list drawn into an owned
;;; framebuffer and read back, then presented once to the window. And a Vulkan
;;; context, created and released. One thread, float traps masked; every
;;; Impeller object is released before the GL context and the window go.

(defconstant +frame-width+ 400)
(defconstant +frame-height+ 300)

(defun frame-display-list (paragraph)
  "The display list of the frame: a white fill, a rectangle of 100 by 100 at
10, 10 in the colour 0.85 0.1 0.1, and PARAGRAPH at 10, 130. The caller
releases it."
  (impeller:with-impeller-handles
      ((builder :display-list-builder (ffi:impeller-display-list-builder-new (cffi:null-pointer)))
       (paint :paint (ffi:impeller-paint-new)))
    (cffi:with-foreign-objects ((color '(:struct ffi:impeller-color))
                                (rect '(:struct ffi:impeller-rect))
                                (point '(:struct ffi:impeller-point)))
      (ffi:impeller-paint-set-color paint (set-color color 1.0 1.0 1.0))
      (ffi:impeller-display-list-builder-draw-paint builder paint)
      (ffi:impeller-paint-set-color paint (set-color color 0.85 0.1 0.1))
      (ffi:impeller-display-list-builder-draw-rect builder (set-rect rect 10.0 10.0 100.0 100.0) paint)
      (ffi:impeller-display-list-builder-draw-paragraph
       builder paragraph (set-slots point '(:struct ffi:impeller-point) :x 10.0 :y 130.0)))
    (let ((display-list (ffi:impeller-display-list-builder-create-display-list-new builder)))
      (when (cffi:null-pointer-p display-list)
        (error "ImpellerDisplayListBuilderCreateDisplayListNew gave NULL."))
      display-list)))

(defun draw-frame (context framebuffer-name display-list)
  "Draw DISPLAY-LIST into the GL framebuffer FRAMEBUFFER-NAME through a surface
that wraps it; the surface is released here. What ImpellerSurfaceDrawDisplayList
returned."
  (cffi:with-foreign-object (size '(:struct ffi:impeller-i-size))
    (set-slots size '(:struct ffi:impeller-i-size) :width +frame-width+ :height +frame-height+)
    (impeller:with-impeller-handles
        ((surface :surface (ffi:impeller-surface-create-wrapped-fbo-new
                            context framebuffer-name ffi:+impeller-pixel-format-rgba8888+ size)))
      (ffi:impeller-surface-draw-display-list surface display-list))))

(deftest-gl the-frame
  (let ((start (get-internal-real-time)) (first-frame nil) (version nil))
    (call-with-gl-window
     +frame-width+ +frame-height+
     (lambda (window)
       (setf version (gl-string +gl-version+))
       (ok (and (stringp version) (search "OpenGL ES" version))
           (format nil "the context is OpenGL ES: ~S" version))
       (sdl:sdl-clear-error)
       (let ((asked 0))
         (impeller:with-impeller-handles
             ((context :context (impeller:make-opengl-es-context
                                 (lambda (name) (incf asked) (resolve name))))
              (paragraph :paragraph (make-paragraph 380.0))
              (display-list :display-list (frame-display-list paragraph)))
           (let ((framebuffer (impeller:make-framebuffer #'resolve +frame-width+ +frame-height+))
                 (asked-for-the-context asked)
                 (text-height (ceiling (ffi:impeller-paragraph-get-height paragraph))))
             (unwind-protect
                  (progn
                    (ok (eq t (draw-frame context (impeller:framebuffer-name framebuffer) display-list))
                        "the display list is drawn into the owned framebuffer")
                    (let ((pixels (impeller:read-framebuffer framebuffer)))
                      (setf first-frame (milliseconds-since start))
                      (ok (equal (list +frame-height+ +frame-width+ 4) (array-dimensions pixels)))
                      (ok (every (lambda (value expected) (<= (abs (- value expected)) 1))
                                 (pixel pixels 60 60) '(217 25 25 255))
                          (format nil "the centre of the rectangle is the red 0.85 0.1 0.1: ~S"
                                  (pixel pixels 60 60)))
                      (dolist (corner '((0 0) (0 399) (299 0) (299 399)))
                        (ok (white-p pixels (first corner) (second corner))
                            (format nil "the corner at row ~D, column ~D is white"
                                    (first corner) (second corner))))
                      (ok (eql 10000 (count-pixels #'red-p pixels :rows '(10 110) :columns '(10 110)))
                          "rows 10 to 109 and columns 10 to 109 are red, all 10000 pixels")
                      (ok (eql 0 (count-pixels #'red-p pixels :rows '(10 110) :columns '(10 110)
                                                             :outside t))
                          "no red pixel lies outside the rectangle's rows and columns")
                      (ok (red-p pixels 10 10) "its first pixel is at row 10, column 10")
                      (ok (white-p pixels 9 10))
                      (ok (white-p pixels 10 9))
                      (ok (red-p pixels 109 109) "its last at row 109, column 109")
                      (ok (white-p pixels 110 109))
                      (ok (white-p pixels 109 110))
                      (ok (< 24 text-height 150) "the paragraph is one or more lines high")
                      (let ((text-rows (list 130 (+ 130 text-height))))
                        (ok (> (count-pixels #'dark-p pixels :rows text-rows :columns '(10 390)) 500)
                            "the paragraph's box holds dark pixels: the text")
                        (ok (eql 0 (count-pixels #'dark-p pixels :rows text-rows :columns '(10 390)
                                                                   :outside t))
                            "and there are none outside it")
                        (ok (eql 0 (count-pixels
                                    (lambda (pixels row column)
                                      (not (or (white-p pixels row column)
                                               (and (<= 10 row 109) (<= 10 column 109)))))
                                    pixels :rows text-rows :columns '(10 390) :outside t))
                            "outside the rectangle and the paragraph's box every pixel is white")))
                    (impeller:unbind-framebuffer framebuffer)
                    (ok (eq t (draw-frame context 0 display-list))
                        "the same display list is drawn to the window's framebuffer")
                    (ok (eq t (sdl:sdl-gl-swap-window window)) "and presented: the swap")
                    (ok (= asked-for-the-context asked)
                        "the resolver is not called once make-opengl-es-context has returned")
                    (ok (= +gl-no-error+ (gl-error)) "no GL error is left"))
               (impeller:destroy-framebuffer framebuffer)))))
       (ok (equal "" (sdl:sdl-get-error)) "SDL has no error")))
    (ok (integerp first-frame) "the frame was read back")
    (diag (format nil "GL_VERSION ~A; first frame read back ~D ms after the test began"
                  version first-frame))))

(cffi:defcallback vulkan-proc-address :pointer
    ((instance :pointer) (name :string) (get-instance-proc-addr :pointer))
  ;; The user data is vkGetInstanceProcAddr, as SDL found it.
  (cffi:foreign-funcall-pointer get-instance-proc-addr () :pointer instance :string name :pointer))

(deftest-gl a-vulkan-context-is-created-and-released
  (impeller:call-with-impeller-float-traps
   (lambda ()
     (sdl3:open-sdl3 :subsystems '(:video :events))
     (unwind-protect
          (progn
            (ok (eq t (sdl:sdl-vulkan-load-library (cffi:null-pointer)))
                (format nil "SDL loads the Vulkan loader~@[: ~A~]"
                        (let ((message (sdl:sdl-get-error))) (and (string/= message "") message))))
            (unwind-protect
                 (let ((loader (sdl:sdl-vulkan-get-vk-get-instance-proc-addr)))
                   (ok (not (cffi:null-pointer-p loader)) "and gives vkGetInstanceProcAddr")
                   (cffi:with-foreign-objects ((settings '(:struct ffi:impeller-context-vulkan-settings))
                                               (info '(:struct ffi:impeller-context-vulkan-info)))
                     (set-slots settings '(:struct ffi:impeller-context-vulkan-settings)
                                :user-data loader
                                :proc-address-callback (cffi:callback vulkan-proc-address)
                                :enable-vulkan-validation nil)
                     (set-slots info '(:struct ffi:impeller-context-vulkan-info)
                                :vk-instance (cffi:null-pointer)
                                :vk-physical-device (cffi:null-pointer)
                                :vk-logical-device (cffi:null-pointer)
                                :graphics-queue-family-index #xFFFFFFFF
                                :graphics-queue-index #xFFFFFFFF)
                     (impeller:with-impeller-handles
                         ((context :context (ffi:impeller-context-create-vulkan-new
                                             ffi:+impeller-version+ settings)))
                       (ok (not (cffi:null-pointer-p context)) "a Vulkan context is created")
                       (ok (eq t (ffi:impeller-context-get-vulkan-info context info))
                           "it tells its Vulkan objects")
                       (dolist (member '(:vk-instance :vk-physical-device :vk-logical-device))
                         (ok (not (cffi:null-pointer-p
                                   (slot info '(:struct ffi:impeller-context-vulkan-info) member)))
                             (format nil "~S is set" member)))
                       (ok (< (slot info '(:struct ffi:impeller-context-vulkan-info)
                                    :graphics-queue-family-index)
                              64)
                           "the graphics queue family is a small number"))))
              (sdl:sdl-vulkan-unload-library)))
       (sdl3:close-sdl3)))))
