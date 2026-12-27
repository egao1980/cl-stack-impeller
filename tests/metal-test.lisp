(in-package #:cl-stack-impeller/tests)

;;; Slice UI6: an Impeller context, a target to read back and a layer to present to
;;; through Metal, behind the names OpenGL ES has. No case shows or needs a window:
;;; the layers here belong to none.

(defmacro with-boxes ((variable boxes) &body body)
  "Run BODY with VARIABLE bound to a display list of BOXES."
  `(impeller:with-impeller-float-traps
     (impeller:with-impeller-handles ((,variable :display-list (boxes-display-list ,boxes)))
       ,@body)))

(defun draw-boxes (context framebuffer boxes)
  "Draw BOXES into FRAMEBUFFER and read it back."
  (with-boxes (display-list boxes)
    (unless (eq t (impeller:draw-display-list context framebuffer display-list))
      (error "draw-display-list did not answer T")))
  (impeller:read-framebuffer framebuffer))

(defun call-with-metal-framebuffer (width height function)
  "Call FUNCTION with a Metal context and a framebuffer of WIDTH by HEIGHT."
  (impeller:with-impeller-context (context :metal)
    (let ((framebuffer (impeller:make-framebuffer :metal width height)))
      (unwind-protect (funcall function context framebuffer)
        (impeller:destroy-framebuffer framebuffer)))))

(defun picture-of (width height boxes)
  "What BOXES, opaque and on whole pixels, must read as: the pixels themselves."
  (let ((pixels (make-array (list height width 4) :element-type '(unsigned-byte 8)
                                                  :initial-element 0)))
    (loop for (x y box-width box-height channels) in boxes
          do (loop for row from (max y 0) below (min height (+ y box-height))
                   do (loop for column from (max x 0) below (min width (+ x box-width))
                            do (loop for channel below 4
                                     do (setf (aref pixels row column channel)
                                              (nth channel channels))))))
    pixels))

;;; --- where there is no Metal ---

(deftest metal-elsewhere-is-a-clear-condition
  (if (metal-platform-p)
      (skip "Metal is here")
      (let ((somewhere (cffi:make-pointer 4096)))
        (loop for (what call)
                in (list (list "make-impeller-context" (lambda () (impeller:make-impeller-context :metal)))
                         (list "with-impeller-context"
                               (lambda () (impeller:with-impeller-context (context :metal) context)))
                         (list "make-framebuffer" (lambda () (impeller:make-framebuffer :metal 4 4)))
                         (list "metal-device-name" (lambda () (impeller:metal-device-name)))
                         (list "draw-display-list to a layer"
                               (lambda ()
                                 (impeller:draw-display-list somewhere somewhere somewhere
                                                             :width 4 :height 4))))
              for condition = (handler-case (progn (funcall call) nil)
                                (impeller:impeller-metal-unavailable (condition) condition))
              do (ok condition (format nil "~A signals impeller-metal-unavailable" what))
                 (when condition
                   (ok (typep condition 'impeller:impeller-error))
                   (ok (equal (impeller:impeller-platform)
                              (impeller:impeller-metal-unavailable-platform condition)))
                   (ok (search (impeller:impeller-platform) (princ-to-string condition))
                       "the report names the platform"))))))

(deftest an-autorelease-pool-is-only-a-body-elsewhere
  (ok (equal '(1 2) (multiple-value-list (impeller:with-metal-autorelease-pool (values 1 2))))
      "the values of the body, on every platform")
  (ok (eq :out (catch 'out (impeller:with-metal-autorelease-pool (throw 'out :out))))
      "and any way out of it"))

(deftest what-is-neither-interface-is-a-type-error
  (let ((somewhere (cffi:make-pointer 4096)))
    (ok (signals (impeller:make-impeller-context :vulkan) 'type-error))
    (ok (signals (impeller:make-framebuffer :vulkan 4 4) 'type-error))
    (ok (signals (impeller:draw-display-list somewhere :window somewhere) 'type-error))
    (ok (signals (impeller:draw-display-list somewhere 0 somewhere) 'type-error)
        "a framebuffer name without its size")
    (ok (signals (impeller:draw-display-list somewhere 0 somewhere :width 0 :height 4) 'type-error))
    (ok (signals (impeller:draw-display-list somewhere somewhere somewhere) 'type-error)
        "a layer without its size")
    (ok (signals (impeller:draw-display-list somewhere (cffi:null-pointer) somewhere :width 4 :height 4)
            'impeller:impeller-null-argument)
        "no layer")))

;;; --- a target that is read back ---

(deftest metal-draws-and-reads-back
  (on-metal
    (diag (format nil "Metal device: ~A" (impeller:metal-device-name)))
    (ok (plusp (length (impeller:metal-device-name))) "the device has a name")
    ;; Not symmetric in either direction, and no two channels alike.
    (let ((boxes '((0 0 37 23 (255 255 255 255)) (3 2 10 5 (217 25 102 255)) (30 20 7 3 (0 51 204 255)))))
      (call-with-metal-framebuffer
       37 23
       (lambda (context framebuffer)
         (ok (equal '(37 23) (list (impeller:framebuffer-width framebuffer)
                                   (impeller:framebuffer-height framebuffer))))
         (ok (null (impeller:framebuffer-name framebuffer)) "it has no GL name")
         (let ((pixels (draw-boxes context framebuffer boxes)))
           (ok (typep pixels '(simple-array (unsigned-byte 8) (23 37 4))))
           (ok (equalp (picture-of 37 23 boxes) pixels)
               "row 0 is the top, the channels are red, green, blue, alpha, every pixel is right")
           (ok (equalp pixels (impeller:read-framebuffer framebuffer)) "and it can be read again")))))))

(deftest metal-pixels-are-premultiplied-over-nothing
  (on-metal
    (call-with-metal-framebuffer
     8 8
     (lambda (context framebuffer)
       (ok (every #'zerop (make-array 256 :displaced-to (impeller:read-framebuffer framebuffer)
                                          :element-type '(unsigned-byte 8)))
           "nothing drawn yet: transparent")
       (draw-boxes context framebuffer '((0 0 8 8 (9 9 9 255))))
       (let ((pixels (draw-boxes context framebuffer '((0 0 4 8 (255 0 0 51))))))
         (ok (equal '(51 0 0 51) (pixel pixels 3 3)) "red at a fifth")
         (ok (equal '(0 0 0 0) (pixel pixels 3 4))
             "where nothing is drawn: a drawing clears what was there"))))))

(deftest metal-targets-of-many-sizes
  (on-metal
    (impeller:with-impeller-context (context :metal)
      (loop for (width height) in '((1 1) (3 2) (64 1) (1 64) (255 17) (1601 1203))
            for boxes = (list (list 0 0 width height '(10 20 30 255))
                              (list (1- width) (1- height) 1 1 '(200 100 50 255)))
            for framebuffer = (impeller:make-framebuffer :metal width height)
            do (unwind-protect
                    (ok (equalp (picture-of width height boxes) (draw-boxes context framebuffer boxes))
                        (format nil "~D by ~D" width height))
                 (impeller:destroy-framebuffer framebuffer))))))

(deftest a-metal-target-that-cannot-be-made-is-a-call-error
  (on-metal
    (ok (signals (impeller:make-framebuffer :metal 100000 4) 'impeller:impeller-call-error)
        "wider than any Metal texture")
    (ok (signals (impeller:make-framebuffer :metal 0 4) 'type-error))))

(deftest a-destroyed-metal-target-is-an-error
  (on-metal
    (impeller:with-impeller-context (context :metal)
      (let ((framebuffer (impeller:make-framebuffer :metal 4 4)))
        (draw-boxes context framebuffer '((0 0 4 4 (1 2 3 255))))
        (ok (signals (impeller:bind-framebuffer framebuffer) 'impeller:impeller-error)
            "Metal has nothing to bind")
        (impeller:unbind-framebuffer framebuffer)
        (ok (eq t (impeller:destroy-framebuffer framebuffer)))
        (ok (eq nil (impeller:destroy-framebuffer framebuffer)) "the second time")
        (ok (search "destroyed" (prin1-to-string framebuffer)))
        (ok (signals (impeller:read-framebuffer framebuffer) 'impeller:impeller-framebuffer-destroyed))
        (with-boxes (display-list '((0 0 4 4 (1 2 3 255))))
          (ok (signals (impeller:draw-display-list context framebuffer display-list)
                  'impeller:impeller-framebuffer-destroyed)))))))

(deftest a-metal-picture-is-finished-when-it-is-read
  ;; Heavy, different pictures, read at once. The same target read again later has what the
  ;; GPU made in the end: a difference is a read that did not wait.
  (on-metal
    (let ((early 0) (repeated 0) (previous nil) (frames 60))
      (call-with-metal-framebuffer
       1200 900
       (lambda (context framebuffer)
         (dotimes (frame frames)
           (let ((at-once (draw-boxes context framebuffer (heavy-boxes (1+ frame) 1200 900))))
             (sleep 0.06)
             (when (plusp (differing-pixels at-once (impeller:read-framebuffer framebuffer)))
               (incf early))
             (when (and previous (zerop (differing-pixels previous at-once))) (incf repeated))
             (setf previous at-once)))))
      (ok (eql 0 early) (format nil "~D of ~D pictures were read before they were finished" early frames))
      (ok (eql 0 repeated) "every picture differs from the one before"))))

(deftest two-metal-targets-keep-their-own-pictures
  (on-metal
    (impeller:with-impeller-context (context :metal)
      (let ((one (impeller:make-framebuffer :metal 20 10))
            (other (impeller:make-framebuffer :metal 20 10)))
        (unwind-protect
             (with-boxes (red '((0 0 20 10 (255 0 0 255))))
               (with-boxes (blue '((0 0 20 10 (0 0 255 255))))
                 (impeller:draw-display-list context one red)
                 (impeller:draw-display-list context other blue)
                 ;; One that is drawn twice before it is read has the second picture.
                 (impeller:draw-display-list context other red)
                 (impeller:draw-display-list context other blue)
                 (ok (equal '(255 0 0 255) (pixel (impeller:read-framebuffer one) 5 5)))
                 (ok (equal '(0 0 255 255) (pixel (impeller:read-framebuffer other) 5 5)))))
          (impeller:destroy-framebuffer one)
          (impeller:destroy-framebuffer other))))))

(deftest a-thousand-metal-frames-leak-nothing
  (on-metal
    (let ((device (system-device)) (wrong 0))
      (unwind-protect
           (call-with-metal-framebuffer
            400 300
            (lambda (context framebuffer)
              (flet ((frames (count)
                       (dotimes (index count)
                         (let* ((octet (mod index 256))
                                (pixels (draw-boxes context framebuffer
                                                    (list (list 0 0 400 300 (list octet 7 9 255))))))
                           (unless (equal (list octet 7 9 255) (pixel pixels 299 399)) (incf wrong)))))
                     (state ()
                       (sb-ext:gc :full t)
                       (list (msg device "currentAllocatedSize" :uint64) (process-footprint))))
                (frames 100)
                (let ((before (state)) (picture (* 400 300 4)))
                  (frames 1000)
                  (let* ((after (state))
                         (device-growth (- (first after) (first before)))
                         (growth (- (second after) (second before))))
                    (diag (format nil "1000 frames: the device's memory grew by ~D bytes, the process by ~D"
                                  device-growth growth))
                    (ok (eql 0 wrong) "every frame reads as its own colour")
                    (ok (< device-growth (* 10 picture)) "no texture or buffer a frame stays")
                    (ok (< growth (* 100 picture)) "nor memory of the process"))))))
        (msg device "release" :void)))))

;;; --- a layer that is presented ---

(deftest a-metal-layer-is-drawn-and-presented
  (on-metal
    (impeller:with-impeller-context (context :metal)
      (call-with-layer
       64 48
       (lambda (layer)
         (with-boxes (display-list '((0 0 64 48 (1 2 3 255))))
           (ok (loop repeat 20 always (eq t (impeller:draw-display-list context layer display-list
                                                                        :width 64 :height 48)))
               "20 frames")
           (ok (eq t (impeller:draw-display-list context layer display-list :width 100 :height 80))
               "another size")))))
    (let ((layer (msg (msg (objc-class "CAMetalLayer") "alloc" :pointer) "init" :pointer)))
      (unwind-protect
           (impeller:with-impeller-context (context :metal)
             (with-boxes (display-list '((0 0 10 10 (1 2 3 255))))
               (ok (eq t (impeller:draw-display-list context layer display-list :width 10 :height 10))
                   "a layer without a device or a size, as a window library makes it")))
        (msg layer "release" :void)))))

(deftest a-layer-without-a-drawable-is-told-and-not-waited-for-forever
  (on-metal
    (let ((layer (drained-layer)))
      (msg layer "setAllowsNextDrawableTimeout:" :uint8 0 :void)
      (impeller:with-impeller-context (context :metal)
        (with-boxes (display-list '((0 0 32 32 (1 2 3 255))))
          (ok (eq nil (impeller:draw-display-list context layer display-list :width 32 :height 32))
              "no drawable: NIL")
          (ok (eql 1 (msg layer "allowsNextDrawableTimeout" :uint8))
              "and the system's wait for one has its limit of a second, whatever the host had set")))
      (msg layer "release" :void))))
