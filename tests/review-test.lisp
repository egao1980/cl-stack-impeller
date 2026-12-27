(in-package #:cl-stack-impeller/tests)

;;; The findings of the independent review of slice UI1 (2026-12-25), each as the
;;; smallest test that failed because of it. Public symbols only, as elsewhere.
;;; Where the library cannot be made to misbehave, an exported function of the
;;; generated package is replaced for the time of the test.

(defconstant +gl-pack-row-length+ #x0D02)
(defconstant +gl-pack-skip-rows+ #x0D03)
(defconstant +gl-pack-skip-pixels+ #x0D04)
(defconstant +gl-pack-alignment+ #x0D05)
(defconstant +gl-pixel-pack-buffer+ #x88EB)
(defconstant +gl-pixel-pack-buffer-binding+ #x88ED)
(defconstant +gl-stream-read+ #x88E1)

(defun call-with-function (name replacement function)
  "Call FUNCTION while the global function NAME is REPLACEMENT."
  (let ((original (fdefinition name)))
    (unwind-protect
         (progn (setf (fdefinition name) replacement)
                (funcall function))
      (setf (fdefinition name) original))))

(defun compiler-warnings (lambda-expression)
  "The warnings, style warnings included, of compiling LAMBDA-EXPRESSION, as text;
and the compiled function."
  (let* ((warnings '())
         (function (handler-bind ((warning (lambda (condition)
                                             (push (princ-to-string condition) warnings)
                                             (muffle-warning condition))))
                     (compile nil lambda-expression))))
    (values (nreverse warnings) function)))

(defun gl-paint-corner ()
  "Paint the bound framebuffer of 3 by 2 pixels blue, its top right pixel green."
  (gl-clear 0.2 0.4 0.6 1.0)
  (gl-clear 0.0 1.0 0.0 1.0 '(2 1 1 1)))

(defun corner-painted-p (pixels)
  "True when PIXELS are what GL-PAINT-CORNER painted."
  (loop for row below 2
        always (loop for column below 3
                     always (equal (if (and (= row 0) (= column 2))
                                       '(0 255 0 255)
                                       '(51 102 153 255))
                                   (pixel pixels row column)))))

;;; --- the framebuffer ---

(deftest-gl a-destroyed-framebuffer-is-an-error
  (call-with-gl-window
   64 48
   (lambda (window)
     (declare (ignore window))
     (let* ((framebuffer (impeller:make-framebuffer #'resolve 3 2))
            (name (impeller:framebuffer-name framebuffer)))
       (impeller:destroy-framebuffer framebuffer)
       (ok (signals (impeller:read-framebuffer framebuffer) 'impeller:impeller-error)
           "read-framebuffer")
       (ok (signals (impeller:bind-framebuffer framebuffer) 'impeller:impeller-error)
           "bind-framebuffer")
       (let ((condition (handler-case (impeller:bind-framebuffer framebuffer)
                          (impeller:impeller-framebuffer-destroyed (condition) condition))))
         (ok (eq framebuffer (impeller:impeller-framebuffer-destroyed-framebuffer condition))
             "the condition holds the framebuffer")
         (ok (search "destroyed" (princ-to-string condition))))
       (ok (not (gl "glIsFramebuffer" :unsigned-int name (:boolean :uint8)))
           "the GL framebuffer object did not come back")
       (ok (= +gl-no-error+ (gl-error)) "no GL call was made that fails")
       (impeller:unbind-framebuffer framebuffer)
       (ok (eql 0 (gl-integer +gl-framebuffer-binding+))
           "unbind-framebuffer binds the window's framebuffer, destroyed or not")
       (ok (eq nil (impeller:destroy-framebuffer framebuffer)))))))

(deftest-gl a-framebuffer-is-read-whatever-the-pack-state
  (call-with-gl-window
   64 48
   (lambda (window)
     (declare (ignore window))
     (let ((framebuffer (impeller:make-framebuffer #'resolve 3 2)))
       (gl-paint-corner)
       (ok (corner-painted-p (impeller:read-framebuffer framebuffer)) "with GL's defaults")
       (gl "glPixelStorei" :unsigned-int +gl-pack-row-length+ :int 2 :void)
       (ok (corner-painted-p (impeller:read-framebuffer framebuffer)) "with a row length of 2")
       (ok (eql 2 (gl-integer +gl-pack-row-length+)) "which is put back")
       ;; The buffer takes what a read that trusts this state would write past the pixels.
       (cffi:with-foreign-object (buffer :unsigned-int)
         (gl "glGenBuffers" :int 1 :pointer buffer :void)
         (let ((name (cffi:mem-ref buffer :unsigned-int))
               (odd (list +gl-pack-row-length+ 5 +gl-pack-skip-rows+ 1
                          +gl-pack-skip-pixels+ 1 +gl-pack-alignment+ 8)))
           (gl "glBindBuffer" :unsigned-int +gl-pixel-pack-buffer+ :unsigned-int name :void)
           (gl "glBufferData" :unsigned-int +gl-pixel-pack-buffer+ :ssize 4096
               :pointer (cffi:null-pointer) :unsigned-int +gl-stream-read+ :void)
           (loop for (parameter value) on odd by #'cddr
                 do (gl "glPixelStorei" :unsigned-int parameter :int value :void))
           (ok (corner-painted-p (impeller:read-framebuffer framebuffer))
               "with a pack buffer, skipped rows and pixels, a row length and an alignment of 8")
           (ok (eql name (gl-integer +gl-pixel-pack-buffer-binding+)) "the pack buffer is bound again")
           (ok (loop for (parameter value) on odd by #'cddr
                     always (eql value (gl-integer parameter)))
               "and the rest is as it was")
           (gl "glBindBuffer" :unsigned-int +gl-pixel-pack-buffer+ :unsigned-int 0 :void)
           (gl "glDeleteBuffers" :int 1 :pointer buffer :void)))
       (ok (= +gl-no-error+ (gl-error)) "no GL error is left")
       (impeller:destroy-framebuffer framebuffer)))))

(deftest-gl a-read-that-fails-is-a-call-error
  (call-with-gl-window
   64 48
   (lambda (window)
     (declare (ignore window))
     (let ((framebuffer (impeller:make-framebuffer #'resolve 3 2)))
       (gl-paint-corner)
       ;; A framebuffer with no read buffer: glReadPixels is GL_INVALID_OPERATION.
       (gl "glReadBuffer" :unsigned-int 0 :void)
       (let ((condition (handler-case (progn (impeller:read-framebuffer framebuffer) nil)
                          (impeller:impeller-call-error (condition) condition))))
         (ok (typep condition 'impeller:impeller-call-error) "impeller-call-error")
         (when condition
           (ok (equal "glReadPixels" (impeller:impeller-call-error-function condition))
               "that names glReadPixels")))
       (ok (= +gl-no-error+ (gl-error)) "the condition stands for the GL error")
       (gl "glReadBuffer" :unsigned-int +gl-color-attachment0+ :void)
       (gl "glEnable" :unsigned-int #xFFFF :void)
       (ok (corner-painted-p (impeller:read-framebuffer framebuffer))
           "an error another GL call left before is not the read's")
       (gl-error)
       (impeller:destroy-framebuffer framebuffer)))))

;;; --- handles ---

(deftest declarations-in-with-impeller-handles-are-those-of-let*
  (multiple-value-bind (warnings function)
      (compiler-warnings
       '(lambda ()
         (impeller:with-impeller-handles ((a :paint (ffi:impeller-paint-new))
                                          (b :paint (ffi:impeller-paint-new)))
           (declare (ignorable a b))
           1)))
    (ok (equal '() warnings) "ignorable, for every variable")
    (ok (eql 1 (impeller:with-impeller-float-traps (funcall function)))))
  (multiple-value-bind (warnings function)
      (compiler-warnings
       '(lambda ()
         (impeller:with-impeller-handles ((a :paint (ffi:impeller-paint-new))
                                          (b :paint (progn (ffi:impeller-paint-retain a) a)))
           (declare (type cffi:foreign-pointer a) (ignore b))
           (cffi:pointer-address a))))
    (ok (equal '() warnings) "a type for one and ignore for the other")
    (ok (plusp (impeller:with-impeller-float-traps (funcall function)))
        "a form sees the variables before it"))
  (flet ((warnings (declarations)
           (values (compiler-warnings
                    `(lambda ()
                       (impeller:with-impeller-handles
                           ((a :paint (ffi:impeller-paint-new))
                            (b :paint (progn (ffi:impeller-paint-retain a) a)))
                         ,@declarations
                         1))))))
    (ok (equal '() (warnings '((declare (ignore b))))) "a variable only a later form uses is used")
    (ok (warnings '()) "one that nothing uses is a warning, as in let*")))

(defun processor-traps-p ()
  "Whether a division by zero signals here. Many arm64 server processors have no float traps:
their enable bits read as zero whatever is written."
  (handler-case (progn (setf *sink* (/ 1d0 *zero*)) nil)
    (division-by-zero () t)))

(deftest the-caller-masks-the-forms-of-with-impeller-handles
  (flet ((run ()
           (impeller:with-impeller-handles
               ((paint :paint (progn (setf *sink* (/ 1d0 *zero*))
                                (impeller:with-impeller-float-traps
                                  (ffi:impeller-paint-new)))))
             (cffi:pointerp paint))))
    (if (processor-traps-p)
        (ok (signals (run) 'division-by-zero) "the macro masks no traps around a form")
        (skip "this processor has no float traps"))
    (ok (eq t (impeller:with-impeller-float-traps (run))) "with-impeller-float-traps around it does")))

(deftest a-release-function-of-another-shape-stops-the-load
  (let* ((bindings (append (ffi:impeller-bindings)
                           '(("OddThingRelease" . odd-thing-release))))
         (file (system-file "src/handles.lisp"))
         (condition (call-with-function 'ffi:impeller-bindings (lambda () bindings)
                                        (lambda ()
                                          (handler-case (progn (load file) nil)
                                            (error (condition) condition))))))
    (ok (typep condition 'error) "a name that is not Impeller...Release is an error at load")
    (if condition
        (ok (search "ODD-THING-RELEASE" (princ-to-string condition)) "that names the function")
        ;; It was loaded with the odd binding: load it again as it should be.
        (load file))))

;;; --- the version ---

(deftest a-library-of-another-variant-is-a-version-mismatch
  (call-with-function
   'ffi:impeller-get-version (lambda () (packed-version 2 1 4 0))
   (lambda ()
     (dolist (arguments '(() ("1.4.0")))
       (let* ((seen nil)
              (result (handler-bind ((impeller:impeller-version-mismatch
                                       (lambda (condition)
                                         (setf seen condition)
                                         (continue condition))))
                        (apply #'impeller:check-impeller-version arguments))))
         (ok seen "1.4.0 of variant 2 is not the library of the bindings")
         (when seen
           (ok (not (equal (impeller:impeller-version-mismatch-expected seen)
                           (impeller:impeller-version-mismatch-actual seen)))
               "the condition tells the two apart"))
         (ok (equal "1.4.0" result) "continue returns the library's version")))))
  (ok (equal "1.4.0" (impeller:check-impeller-version)) "the real library is of the header's variant"))

;;; --- the generator ---

(deftest lines-are-joined-before-comments-are-stripped
  (dolist (line-end (list "" (string #\Return)))
    (flet ((line (text) (concatenate 'string text line-end)))
      (call-with-include-directory
       (list (cons "spliced.h"
                   (mapcar #'line
                           '("#define IMPELLER_VERSION_VARIANT 1"
                             "#define IMPELLER_VERSION_MAJOR 1"
                             "#define IMPELLER_VERSION_MINOR 4"
                             "#define IMPELLER_VERSION_PATCH 0"
                             "#define IMPELLER_SPLICED 1\\"
                             "2"
                             "IMPELLER_DEFINE_HANDLE(ImpellerPaint);"
                             "// old: \\"
                             "IMPELLER_EXPORT void ImpellerOld(ImpellerPaint p);"
                             "IMPELLER_EXPORT void ImpellerNew(ImpellerPaint p);"))))
       (lambda (directory)
         (let ((text (generated-text directory "spliced.h")))
           (ok (search (quoted "ImpellerNew") text) "the prototype after the comment is bound")
           (ok (not (search (quoted "ImpellerOld") text))
               "the one on the comment's continued line is not")
           (ok (search "+impeller-spliced+ 12" text :test #'char-equal)
               "nothing is left where two lines are joined")))))))
