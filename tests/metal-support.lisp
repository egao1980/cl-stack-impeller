(in-package #:cl-stack-impeller/tests)

;;; Pictures of filled boxes, and the Objective-C calls the Metal tests make
;;; themselves: a CAMetalLayer that belongs to no window, as a host's window would
;;; have one. macOS on arm64 only: nothing here is called elsewhere.

(defun metal-platform-p () (uiop:os-macosx-p))

(defmacro on-metal (&body body)
  "Run BODY on macOS inside an autorelease pool, float traps masked; skip elsewhere."
  `(if (metal-platform-p)
       (impeller:with-impeller-float-traps (call-with-pool (lambda () ,@body)))
       (skip "Metal: macOS only")))

(defun full-gc ()
  #+sbcl (sb-ext:gc :full t)
  #+miser (miser-ext:gc :full t)
  #+ccl (ccl:gc)
  #+ecl (ext:gc t)
  #+abcl (ext:gc))

(defun native (name)
  (or (cffi:foreign-symbol-pointer name) (error "no foreign symbol ~A" name)))

(defun call-with-pool (function)
  (let ((pool (cffi:foreign-funcall-pointer (native "objc_autoreleasePoolPush") () :pointer)))
    (unwind-protect (funcall function)
      (cffi:foreign-funcall-pointer (native "objc_autoreleasePoolPop") () :pointer pool :void))))

(defun objc-class (name)
  (let ((class (cffi:foreign-funcall-pointer (native "objc_getClass") () :string name :pointer)))
    (when (cffi:null-pointer-p class) (error "no Objective-C class ~A" name))
    class))

(defun selector (name)
  (cffi:foreign-funcall-pointer (native "sel_registerName") () :string name :pointer))

(defmacro msg (receiver selector &rest types-and-values)
  "Send SELECTOR to RECEIVER; the arguments as in CFFI:FOREIGN-FUNCALL, the return type last."
  `(cffi:foreign-funcall-pointer (native "objc_msgSend") ()
                                 :pointer ,receiver :pointer (selector ,selector)
                                 ,@types-and-values))

(defun system-device ()
  "The system's Metal device, the caller's to release."
  (cffi:foreign-funcall-pointer (native "MTLCreateSystemDefaultDevice") () :pointer))

(defun process-footprint ()
  "The physical footprint of this process in bytes (proc_pid_rusage, RUSAGE_INFO_V0)."
  (cffi:with-foreign-object (info :uint8 256)
    (let ((pid (cffi:foreign-funcall-pointer (native "getpid") () :int)))
      (unless (zerop (cffi:foreign-funcall-pointer (native "proc_pid_rusage") ()
                                                   :int pid :int 0 :pointer info :int))
        (error "proc_pid_rusage failed"))
      (cffi:mem-ref info :uint64 72))))

(cffi:defcallback no-drawable :pointer ((layer :pointer) (selector :pointer))
  (declare (ignore layer selector))
  (cffi:null-pointer))

(defun drained-layer ()
  "A CAMetalLayer whose nextDrawable gives nil, as the layer of a covered window may. A layer
of no window gives any number of drawables, so this one is of a class of its own. The
caller releases it."
  (let ((class (cffi:foreign-funcall-pointer (native "objc_allocateClassPair") ()
                                             :pointer (objc-class "CAMetalLayer")
                                             :string (format nil "DrainedLayer~D" (random 1000000000))
                                             :uint64 0 :pointer)))
    (cffi:foreign-funcall-pointer (native "class_addMethod") ()
                                  :pointer class :pointer (selector "nextDrawable")
                                  :pointer (cffi:callback no-drawable) :string "@@:" :uint8)
    (cffi:foreign-funcall-pointer (native "objc_registerClassPair") () :pointer class :void)
    (msg (msg class "alloc" :pointer) "init" :pointer)))

(defun call-with-layer (width height function)
  "Call FUNCTION with a CAMetalLayer that belongs to no window, WIDTH by HEIGHT pixels."
  (let ((layer (msg (msg (objc-class "CAMetalLayer") "alloc" :pointer) "init" :pointer))
        (device (system-device)))
    (unwind-protect
         (progn
           (msg layer "setDevice:" :pointer device :void)
           (msg layer "setPixelFormat:" :uint64 80 :void) ; MTLPixelFormatBGRA8Unorm
           (msg layer "setFramebufferOnly:" :uint8 0 :void)
           (msg layer "setDrawableSize:" :double (float width 1d0) :double (float height 1d0) :void)
           (funcall function layer))
      (msg device "release" :void)
      (msg layer "release" :void))))

(defun boxes-display-list (boxes)
  "A display list of filled rectangles, (X Y WIDTH HEIGHT (R G B A)) with colours in
octets. The caller releases it."
  (impeller:with-impeller-handles
      ((builder :display-list-builder (ffi:impeller-display-list-builder-new (cffi:null-pointer)))
       (paint :paint (ffi:impeller-paint-new)))
    (cffi:with-foreign-objects ((color '(:struct ffi:impeller-color))
                                (rect '(:struct ffi:impeller-rect)))
      (loop for (x y width height channels) in boxes
            do (ffi:impeller-paint-set-color
                paint (apply #'set-color color (mapcar (lambda (octet) (/ octet 255.0)) channels)))
               (ffi:impeller-display-list-builder-draw-rect
                builder (set-rect rect (float x 1.0) (float y 1.0) (float width 1.0) (float height 1.0))
                paint)))
    (ffi:impeller-display-list-builder-create-display-list-new builder)))

(defun heavy-boxes (seed width height &key (layers 300))
  "LAYERS translucent boxes over the whole of WIDTH by HEIGHT, which a GPU cannot leave
out, in colours that differ with SEED."
  (cons (list 0 0 width height (list (mod (* seed 83) 256) (mod (* seed 47) 256) 128 255))
        (loop for index below layers
              for value = (+ (* seed 31) (* index 17))
              collect (list (mod value 7) (mod value 5) width height
                            (list (mod value 256) (mod (* 3 value) 256) (mod (* 7 value) 256) 40)))))

(defun differing-pixels (one other)
  "How many pixels of two pictures of one size differ."
  (loop with count = 0
        for start below (array-total-size one) by 4
        do (unless (loop for index from start below (+ start 4)
                         always (= (row-major-aref one index) (row-major-aref other index)))
             (incf count))
        finally (return count)))
