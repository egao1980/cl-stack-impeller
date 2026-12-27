(in-package #:cl-stack-impeller)

;;; Metal, on macOS: Objective-C through the runtime's C functions, so that no compiled
;;; Objective-C is needed. A message is objc_msgSend called with the C types of its
;;; method: right on arm64, the only Mac this package has a library for. The file compiles
;;; everywhere and looks its functions up when it runs.
;;;
;;; A target to read back is a CAMetalLayer that belongs to no window. Impeller takes the
;;; layer's drawable as a surface and draws with a command queue of its own that cannot be
;;; asked when it is done. READ-FRAMEBUFFER therefore waits twice: IOSurfaceLock on the
;;; drawable's memory, then a copy by a queue of ours, whose end can be waited for.
;;; probe/metal-probe.lisp and the test A-METAL-PICTURE-IS-FINISHED-WHEN-IT-IS-READ
;;; measure it.

(defconstant +metal-bgra8+ 80 "MTLPixelFormatBGRA8Unorm, the format of a layer.")
(defconstant +metal-command-completed+ 4 "MTLCommandBufferStatusCompleted.")
(defconstant +largest-metal-target+ 16384
  "The widest and highest 2D texture of every Mac GPU. Metal ends the process on a larger one.")
(defconstant +iosurface-lock-read-only+ 1)

(defun metal-platform-p () (uiop:os-macosx-p))

(defun require-metal ()
  (unless (metal-platform-p)
    (error 'impeller-metal-unavailable :platform (impeller-platform))))

(defun native-function (name)
  (or (cffi:foreign-symbol-pointer name)
      (error 'impeller-call-error :function name)))

(defmacro native (name &rest types-and-values)
  "Call the C function NAME of the system, as CFFI:FOREIGN-FUNCALL."
  `(cffi:foreign-funcall-pointer (native-function ,name) () ,@types-and-values))

(defmacro send (receiver selector &rest types-and-values)
  "Send the message SELECTOR to RECEIVER, arguments and return type as in CFFI:FOREIGN-FUNCALL."
  `(native "objc_msgSend" :pointer ,receiver
           :pointer (native "sel_registerName" :string ,selector :pointer)
           ,@types-and-values))

(defun objc-class (name)
  (let ((class (native "objc_getClass" :string name :pointer)))
    (if (cffi:null-pointer-p class)
        (error 'impeller-call-error :function name)
        class)))

(defun call-with-metal-autorelease-pool (function)
  "Call FUNCTION as WITH-METAL-AUTORELEASE-POOL runs its body."
  (if (metal-platform-p)
      (let ((pool (native "objc_autoreleasePoolPush" :pointer)))
        (unwind-protect (funcall function)
          (with-impeller-float-traps (native "objc_autoreleasePoolPop" :pointer pool :void))))
      (funcall function)))

(defmacro with-metal-autorelease-pool (&body body)
  "Run BODY and return its values. On macOS the Objective-C objects that Impeller or the
system leaves to be released later are released when BODY ends, on every way out: put it
around each frame, or a thread without a pool keeps them. Elsewhere it is only BODY."
  `(call-with-metal-autorelease-pool (lambda () ,@body)))

(defmacro with-metal-calls (&body body)
  "Run BODY, which sends messages, with float traps masked and in an autorelease pool."
  `(with-impeller-float-traps (with-metal-autorelease-pool ,@body)))

(defun new-metal-device ()
  "The system's default Metal device, the one Impeller takes; the caller releases it."
  (let ((device (native "MTLCreateSystemDefaultDevice" :pointer)))
    (if (cffi:null-pointer-p device)
        (error 'impeller-call-error :function "MTLCreateSystemDefaultDevice")
        device)))

(defun metal-device-name ()
  "The name of the GPU Impeller draws with through Metal, such as \"Apple M4\"."
  (require-metal)
  (with-metal-calls
    (let ((device (new-metal-device)))
      (unwind-protect
           (values (send (send device "name" :pointer) "UTF8String" :string))
        (send device "release" :void)))))

(defun make-metal-context ()
  "An ImpellerContext on the system's default Metal device; the caller releases it."
  (require-metal)
  (let ((context (with-metal-calls
                   (cl-stack-impeller.ffi:impeller-context-create-metal-new
                    cl-stack-impeller.ffi:+impeller-version+))))
    (if (cffi:null-pointer-p context)
        (error 'impeller-call-error :function "ImpellerContextCreateMetalNew")
        context)))

;;; --- drawing on a drawable ---

(defun drawable-size (layer)
  "The drawableSize of LAYER, two values. A method that returns a CGSize gives it in two
registers, of which a foreign call can take one: key-value coding gives it in memory."
  (cffi:with-foreign-object (size :double 2)
    (send (send layer "valueForKey:"
                :pointer (send (objc-class "NSString") "stringWithUTF8String:"
                               :string "drawableSize" :pointer)
                :pointer)
          "getValue:size:" :pointer size :uint64 16 :void)
    (values (cffi:mem-aref size :double 0) (cffi:mem-aref size :double 1))))

(defun prepare-layer (layer width height)
  "Give the CAMetalLayer LAYER what Impeller needs. A drawable must be a texture that can be
copied from and to, and a layer that waited for one without a limit could hang the program.
What the layer has already is not set again: setting makes it start with new drawables."
  (when (cffi:null-pointer-p (send layer "device" :pointer))
    (let ((device (new-metal-device)))
      (send layer "setDevice:" :pointer device :void)
      (send device "release" :void)))
  (unless (= +metal-bgra8+ (send layer "pixelFormat" :uint64))
    (send layer "setPixelFormat:" :uint64 +metal-bgra8+ :void))
  (unless (zerop (send layer "framebufferOnly" :uint8))
    (send layer "setFramebufferOnly:" :uint8 0 :void))
  (when (zerop (send layer "allowsNextDrawableTimeout" :uint8))
    (send layer "setAllowsNextDrawableTimeout:" :uint8 1 :void))
  (unless (equal (list (float width 1d0) (float height 1d0))
                 (multiple-value-list (drawable-size layer)))
    ;; A CGSize is two doubles, which arm64 passes as two double arguments.
    (send layer "setDrawableSize:" :double (float width 1d0) :double (float height 1d0) :void)))

(defun draw-on-drawable (context drawable display-list present)
  "Draw DISPLAY-LIST with CONTEXT on DRAWABLE, and PRESENT it when true."
  (with-impeller-handles
      ((surface :surface (cl-stack-impeller.ffi:impeller-surface-create-wrapped-metal-drawable-new
                          context drawable)))
    (unless (cl-stack-impeller.ffi:impeller-surface-draw-display-list surface display-list)
      (error 'impeller-call-error :function "ImpellerSurfaceDrawDisplayList"))
    (when (and present (not (cl-stack-impeller.ffi:impeller-surface-present surface)))
      (error 'impeller-call-error :function "ImpellerSurfacePresent"))))

(defun draw-to-metal-layer (context layer display-list width height)
  "Draw to the next drawable of the CAMetalLayer LAYER and present it: T, or NIL when the
layer had no drawable."
  (require-metal)
  (with-metal-calls
    ;; Each frame: the host may have just made the layer, or resized its window.
    (prepare-layer layer width height)
    (let ((drawable (send layer "nextDrawable" :pointer)))
      (unless (cffi:null-pointer-p drawable)
        (draw-on-drawable context drawable display-list t)
        t))))

;;; --- the target to read back ---

(defstruct (metal-framebuffer
            (:include framebuffer)
            (:constructor %make-metal-framebuffer
                (width height queue layer buffer copy stride objects))
            (:copier nil)
            (:predicate nil))
  "A CAMetalLayer of no window, and shared memory its drawable is copied to when it is read."
  (queue nil :read-only t)
  (layer nil :read-only t)
  (buffer nil :read-only t)
  ;; A texture whose memory is BUFFER, STRIDE octets a row.
  (copy nil :read-only t)
  (stride 0 :type (unsigned-byte 32) :read-only t)
  ;; What DESTROY-FRAMEBUFFER releases, the last made first.
  (objects '() :type list)
  ;; The drawable that holds the picture, retained; NIL before the first drawing.
  (drawable nil))

(defun make-metal-framebuffer (width height)
  "A METAL-FRAMEBUFFER of WIDTH by HEIGHT pixels."
  (require-metal)
  (when (> (max width height) +largest-metal-target+)
    (error 'impeller-call-error :function "-[CAMetalLayer setDrawableSize:]"))
  (let ((objects '()) (made nil)
        ;; 256 is a multiple of every GPU's minimumLinearTextureAlignmentForPixelFormat.
        (stride (* 256 (ceiling (* 4 width) 256))))
    (flet ((own (name object)
             (when (cffi:null-pointer-p object)
               (error 'impeller-call-error :function name))
             (push object objects)
             object))
      (with-metal-calls
        (unwind-protect
             (let* ((device (own "MTLCreateSystemDefaultDevice" (new-metal-device)))
                    (queue (own "-[MTLDevice newCommandQueue]" (send device "newCommandQueue" :pointer)))
                    (layer (own "-[CAMetalLayer init]"
                                (send (send (objc-class "CAMetalLayer") "alloc" :pointer) "init" :pointer)))
                    ;; Options 0: shared by CPU and GPU.
                    (buffer (own "-[MTLDevice newBufferWithLength:options:]"
                                 (send device "newBufferWithLength:options:"
                                       :uint64 (* stride height) :uint64 0 :pointer)))
                    (descriptor (send (objc-class "MTLTextureDescriptor")
                                      "texture2DDescriptorWithPixelFormat:width:height:mipmapped:"
                                      :uint64 +metal-bgra8+ :uint64 width :uint64 height :uint8 0
                                      :pointer))
                    (copy (progn
                            (send descriptor "setStorageMode:" :uint64 0 :void)
                            (own "-[MTLBuffer newTextureWithDescriptor:offset:bytesPerRow:]"
                                 (send buffer "newTextureWithDescriptor:offset:bytesPerRow:"
                                       :pointer descriptor :uint64 0 :uint64 stride :pointer)))))
               ;; A transaction of its own: without one Core Animation opens one that a
               ;; thread with no run loop never ends.
               (send (objc-class "CATransaction") "begin" :void)
               (unwind-protect (prepare-layer layer width height)
                 (send (objc-class "CATransaction") "commit" :void))
               (setf made t)
               (%make-metal-framebuffer width height queue layer buffer copy stride objects))
          (unless made
            (dolist (object objects) (send object "release" :void))))))))

(defun drop-drawable (framebuffer)
  "Give the drawable of FRAMEBUFFER back to its layer."
  (let ((drawable (metal-framebuffer-drawable framebuffer)))
    (when drawable
      (setf (metal-framebuffer-drawable framebuffer) nil)
      (send drawable "release" :void))))

(defmethod draw-to-framebuffer (context (framebuffer metal-framebuffer) display-list)
  (with-metal-calls
    (drop-drawable framebuffer)
    (let ((drawable (send (metal-framebuffer-layer framebuffer) "nextDrawable" :pointer)))
      (when (cffi:null-pointer-p drawable)
        (error 'impeller-call-error :function "-[CAMetalLayer nextDrawable]"))
      ;; Not presented: nobody looks at the layer, and the drawable is kept to be read.
      (draw-on-drawable context drawable display-list nil)
      (setf (metal-framebuffer-drawable framebuffer) (send drawable "retain" :pointer)))))

(defun await-drawable (texture)
  "Wait until the GPU has written what was drawn on TEXTURE, a drawable's."
  (let ((surface (send texture "iosurface" :pointer)))
    (unless (cffi:null-pointer-p surface)
      (unless (zerop (native "IOSurfaceLock" :pointer surface :uint32 +iosurface-lock-read-only+
                             :pointer (cffi:null-pointer) :int))
        (error 'impeller-call-error :function "IOSurfaceLock"))
      (native "IOSurfaceUnlock" :pointer surface :uint32 +iosurface-lock-read-only+
              :pointer (cffi:null-pointer) :int))))

(defun copy-drawable (framebuffer)
  "Copy the drawable of FRAMEBUFFER to its buffer, and wait for the copy."
  (let ((texture (send (metal-framebuffer-drawable framebuffer) "texture" :pointer)))
    (await-drawable texture)
    (let* ((commands (send (metal-framebuffer-queue framebuffer) "commandBuffer" :pointer))
           (encoder (send commands "blitCommandEncoder" :pointer)))
      (send encoder "copyFromTexture:toTexture:"
            :pointer texture :pointer (metal-framebuffer-copy framebuffer) :void)
      (send encoder "endEncoding" :void)
      (send commands "commit" :void)
      (send commands "waitUntilCompleted" :void)
      (unless (= +metal-command-completed+ (send commands "status" :uint64))
        (error 'impeller-call-error :function "-[MTLBlitCommandEncoder copyFromTexture:toTexture:]")))))

(defmethod framebuffer-pixels ((framebuffer metal-framebuffer))
  (let* ((width (framebuffer-width framebuffer))
         (height (framebuffer-height framebuffer))
         (stride (metal-framebuffer-stride framebuffer))
         (pixels (make-array (list height width 4) :element-type '(unsigned-byte 8)
                                                   :initial-element 0)))
    (declare (type (signed-byte 32) width height)
             (type (unsigned-byte 32) stride)
             (type (simple-array (unsigned-byte 8) (* * *)) pixels))
    (when (metal-framebuffer-drawable framebuffer)
      (with-metal-calls
        (copy-drawable framebuffer)
        (let ((memory (send (metal-framebuffer-buffer framebuffer) "contents" :pointer)))
          (declare (type cffi:foreign-pointer memory))
          (dotimes (row height)
            (dotimes (column width)
              (let ((from (+ (* row stride) (* 4 column))))
                (declare (type (unsigned-byte 48) from))
                (flet ((octet (offset) (cffi:mem-ref memory :uint8 (+ from offset))))
                  (declare (inline octet))
                  ;; Blue, green, red, alpha there.
                  (setf (aref pixels row column 0) (octet 2)
                        (aref pixels row column 1) (octet 1)
                        (aref pixels row column 2) (octet 0)
                        (aref pixels row column 3) (octet 3)))))))))
    pixels))

(defmethod bind-framebuffer ((framebuffer metal-framebuffer))
  ;; Drawing somewhere else would be the result of doing nothing.
  (error 'impeller-call-error :function "glBindFramebuffer"))

(defmethod unbind-framebuffer ((framebuffer metal-framebuffer))
  (values))

(defmethod delete-framebuffer ((framebuffer metal-framebuffer))
  (with-metal-calls
    (drop-drawable framebuffer)
    (dolist (object (shiftf (metal-framebuffer-objects framebuffer) '()))
      (send object "release" :void))))
