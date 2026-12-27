(in-package #:cl-stack-impeller/tests)

;;; When may a drawable Impeller has drawn into be read? Each way reads heavy, different
;;; pictures at once, and again a while later: pixels that differ were read too early.
;;; A way that never waits is among them, to show that the pictures are heavy enough.

(defconstant +probe-width+ 1600)
(defconstant +probe-height+ 1200)
(defconstant +probe-stride+ (* 4 +probe-width+))

(defun probe-pixels (pointer)
  (let ((pixels (make-array (* +probe-stride+ +probe-height+) :element-type '(unsigned-byte 8))))
    (cffi:with-pointer-to-vector-data (to pixels)
      (cffi:foreign-funcall-pointer (native "memcpy") () :pointer to :pointer pointer
                                                          :uint64 (length pixels) :pointer))
    pixels))

(defun probe-blit (device queue texture)
  "Copy TEXTURE to shared memory with a command buffer of QUEUE, wait for it, and read that."
  (call-with-pool
   (lambda ()
     (let* ((buffer (msg device "newBufferWithLength:options:"
                         :uint64 (* +probe-stride+ +probe-height+) :uint64 0 :pointer))
            (descriptor (msg (objc-class "MTLTextureDescriptor")
                             "texture2DDescriptorWithPixelFormat:width:height:mipmapped:"
                             :uint64 80 :uint64 +probe-width+ :uint64 +probe-height+ :uint8 0 :pointer)))
       (msg descriptor "setStorageMode:" :uint64 0 :void)
       (let* ((copy (msg buffer "newTextureWithDescriptor:offset:bytesPerRow:"
                         :pointer descriptor :uint64 0 :uint64 +probe-stride+ :pointer))
              (commands (msg queue "commandBuffer" :pointer))
              (encoder (msg commands "blitCommandEncoder" :pointer)))
         (msg encoder "copyFromTexture:toTexture:" :pointer texture :pointer copy :void)
         (msg encoder "endEncoding" :void)
         (msg commands "commit" :void)
         (msg commands "waitUntilCompleted" :void)
         (unless (= 4 (msg commands "status" :uint64))
           (format t "~&blit status ~D~%" (msg commands "status" :uint64)))
         (prog1 (probe-pixels (msg buffer "contents" :pointer))
           (msg copy "release" :void)
           (msg buffer "release" :void)))))))

(defun probe-lock (texture)
  "IOSurfaceLock, read only, and unlock. Its result, or NIL with no IOSurface."
  (let ((surface (msg texture "iosurface" :pointer)))
    (unless (cffi:null-pointer-p surface)
      (prog1 (cffi:foreign-funcall-pointer (native "IOSurfaceLock") () :pointer surface :uint32 1
                                                                       :pointer (cffi:null-pointer) :int)
        (cffi:foreign-funcall-pointer (native "IOSurfaceUnlock") () :pointer surface :uint32 1
                                                                   :pointer (cffi:null-pointer) :int)))))

(defun probe-get-bytes (texture)
  "The texture's memory as it is now: nothing waits."
  (let ((memory (cffi:foreign-alloc :uint8 :count (* +probe-stride+ +probe-height+))))
    (unwind-protect
         (cffi:with-foreign-object (region :uint64 6)
           (loop for value in (list 0 0 0 +probe-width+ +probe-height+ 1)
                 for index from 0
                 do (setf (cffi:mem-aref region :uint64 index) value))
           ;; arm64 passes the 48 octets of an MTLRegion by reference.
           (msg texture "getBytes:bytesPerRow:fromRegion:mipmapLevel:"
                :pointer memory :uint64 +probe-stride+ :pointer region :uint64 0 :void)
           (probe-pixels memory))
      (cffi:foreign-free memory))))

(defun probe-draw (context drawable display-list present)
  (impeller:with-impeller-handles
      ((surface :surface (ffi:impeller-surface-create-wrapped-metal-drawable-new context drawable)))
    (unless (ffi:impeller-surface-draw-display-list surface display-list)
      (format t "~&draw failed~%"))
    (when present
      (unless (ffi:impeller-surface-present surface) (format t "~&present failed~%")))))

(defun probe-way (name context layer device queue present read &key (frames 40))
  "Draw FRAMES pictures; READ each at once, and by lock and blit 80 ms later."
  (let ((early 0) (pixels 0) (no-drawable 0) (draw 0) (wait 0) (previous nil) (same 0))
    (dotimes (frame frames)
      (call-with-pool
       (lambda ()
         (impeller:with-impeller-handles
             ((display-list :display-list
                            (boxes-display-list (heavy-boxes (1+ frame) +probe-width+ +probe-height+))))
           (let ((drawable (msg layer "nextDrawable" :pointer)))
             (if (cffi:null-pointer-p drawable)
                 (incf no-drawable)
                 (let ((texture (msg drawable "texture" :pointer))
                       (start (get-internal-real-time)))
                   (probe-draw context drawable display-list present)
                   (incf draw (milliseconds-since start))
                   (setf start (get-internal-real-time))
                   (let ((first (funcall read texture)))
                     (incf wait (milliseconds-since start))
                     (sleep 0.08)
                     (probe-lock texture)
                     (let* ((late (probe-blit device queue texture))
                            (count (differing-pixels first late)))
                       (when (and previous (zerop (differing-pixels previous late))) (incf same))
                       (setf previous late)
                       (when (plusp count) (incf early) (incf pixels count)))))))))))
    (format t "~&~A, present ~A: ~D of ~D frames read too early (~D pixels); ~D without a drawable; ~D equal to the frame before; draw ~,1F ms, read ~,1F ms a frame~%"
            name present early frames pixels no-drawable same (/ draw frames 1.0) (/ wait frames 1.0))))

(defun run-metal-probe ()
  (if (not (metal-platform-p))
      (format t "~&Metal: macOS only~%")
      (on-metal
        (impeller:with-impeller-handles
            ((context :context (ffi:impeller-context-create-metal-new ffi:+impeller-version+)))
          (let* ((device (system-device))
                 (queue (msg device "newCommandQueue" :pointer)))
            (format t "~&device ~S, minimum linear alignment ~D~%"
                    (msg (msg device "name" :pointer) "UTF8String" :string)
                    (msg device "minimumLinearTextureAlignmentForPixelFormat:" :uint64 80 :uint64))
            (call-with-layer
             +probe-width+ +probe-height+
             (lambda (layer)
               (let ((shared nil))
                 (call-with-pool
                  (lambda ()
                    (let* ((drawable (msg layer "nextDrawable" :pointer))
                           (texture (if (cffi:null-pointer-p drawable)
                                        (error "no drawable")
                                        (msg drawable "texture" :pointer))))
                      ;; Managed (1) is what macOS says of a drawable on Apple's GPUs too, whose memory is one.
                      (setf shared (<= (msg texture "storageMode" :uint64) 1))
                      (format t "~&texture: storage mode ~D, usage ~D, hazard tracking ~D, iosurface ~A, lock ~A~%"
                              (msg texture "storageMode" :uint64) (msg texture "usage" :uint64)
                              (msg texture "hazardTrackingMode" :uint64)
                              (not (cffi:null-pointer-p (msg texture "iosurface" :pointer)))
                              (probe-lock texture)))))
                 (dolist (present '(nil t))
                   (when shared
                     (probe-way "no wait, getBytes" context layer device queue present #'probe-get-bytes)
                     (probe-way "IOSurfaceLock, then getBytes" context layer device queue present
                                (lambda (texture) (probe-lock texture) (probe-get-bytes texture))))
                   (probe-way "blit of our own queue, no lock" context layer device queue present
                              (lambda (texture) (probe-blit device queue texture)))
                   (probe-way "IOSurfaceLock, then blit" context layer device queue present
                              (lambda (texture) (probe-lock texture) (probe-blit device queue texture)))))
               (finish-output)))
            (msg queue "release" :void)
            (msg device "release" :void))))))
