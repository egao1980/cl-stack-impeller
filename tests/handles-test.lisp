(in-package #:cl-stack-impeller/tests)

;;; with-impeller-handles: each handle is bound, and released once on every way
;;; out, the last made first. No window and no graphics context here. A
;;; typography context's destruction is seen by the release callback of a font
;;; registered with it (support.lisp, 'seeing an object die').

(defun new-typography-context ()
  (ffi:impeller-typography-context-new))

(deftest handles-are-bound-and-the-body-values-returned
  (ok (macro-function 'impeller:with-impeller-handles) "with-impeller-handles is a macro")
  (impeller:with-impeller-float-traps
    (ok (equal '(:a :b) (multiple-value-list (impeller:with-impeller-handles () (values :a :b))))
        "with no binding it is the body")
    (ok (equal '(t t t)
               (multiple-value-list
                (impeller:with-impeller-handles ((paint :paint (ffi:impeller-paint-new))
                                                 (builder :path-builder (ffi:impeller-path-builder-new)))
                  (values (and (cffi:pointerp paint) (not (cffi:null-pointer-p paint)))
                          (and (cffi:pointerp builder) (not (cffi:null-pointer-p builder)))
                          (not (cffi:pointer-eq paint builder))))))
        "each variable is the handle its form gave, and the values of the body come back")
    (ok (impeller:with-impeller-handles
            ((typography :typography-context (new-typography-context))
             (builder :paragraph-builder (ffi:impeller-paragraph-builder-new typography)))
          (not (cffi:null-pointer-p builder)))
        "a form sees the handles bound before it")))

(deftest a-handle-is-released-when-the-body-returns
  (impeller:with-impeller-float-traps
    (setf *released* '())
    (let ((inside :unset))
      (impeller:with-impeller-handles ((typography :typography-context (new-typography-context)))
        (register-probe-font typography 1)
        (setf inside (copy-list (released 0))))
      (ok (null inside) "inside the body the context is alive")
      (ok (equal '(1) (released 1)) "when the body has returned the context is destroyed"))))

(deftest a-handle-is-released-once
  (impeller:with-impeller-float-traps
    (setf *released* '())
    (let ((kept nil))
      (impeller:with-impeller-handles ((typography :typography-context (new-typography-context)))
        (register-probe-font typography 2)
        (ffi:impeller-typography-context-retain typography)
        (setf kept typography))
      (ok (null (released 0))
          "one reference was released, not two: the reference retained in the body keeps the context")
      ;; Only when the context is still there: a second release of a dead
      ;; context would be a use after free.
      (when (null (released 0))
        (ffi:impeller-typography-context-release kept))
      (ok (equal '(2) (released 1)) "and releasing that reference destroys it"))))

(deftest a-handle-is-released-on-every-way-out
  (impeller:with-impeller-float-traps
    (setf *released* '())
    (ok (eq :thrown
            (catch 'out
              (impeller:with-impeller-handles ((typography :typography-context (new-typography-context)))
                (register-probe-font typography 3)
                (throw 'out :thrown)))))
    (ok (equal '(3) (released 1)) "a throw out of the body releases the handle")
    (setf *released* '())
    (ok (eq :caught
            (handler-case
                (impeller:with-impeller-handles ((typography :typography-context (new-typography-context)))
                  (register-probe-font typography 4)
                  (error "An error in the body."))
              (error () :caught))))
    (ok (equal '(4) (released 1)) "an error that unwinds the body releases the handle")
    (setf *released* '())
    (ok (eq :returned
            (block out
              (impeller:with-impeller-handles ((typography :typography-context (new-typography-context)))
                (register-probe-font typography 5)
                (return-from out :returned)))))
    (ok (equal '(5) (released 1)) "a return-from out of the body releases the handle")))

(deftest handles-are-released-in-reverse-order
  (impeller:with-impeller-float-traps
    (setf *released* '())
    (impeller:with-impeller-handles ((first :typography-context (new-typography-context))
                                     (second :typography-context (new-typography-context))
                                     (third :typography-context (new-typography-context)))
      (register-probe-font first 1)
      (register-probe-font second 2)
      (register-probe-font third 3))
    (if (uiop:os-macosx-p)
        (ok (equal '(1 2 3) (sort (copy-list (released 3)) #'<))
            "each is released; the order cannot be seen, CoreText lets go of the fonts in its own")
        (ok (equal '(1 2 3) (released 3)) "the last made is released first: 3, then 2, then 1"))))

(deftest a-null-from-a-constructor-is-a-call-error
  ;; Impeller refuses a context to a caller of another version, on every platform.
  (impeller:with-impeller-float-traps
    (let* ((body-ran nil)
           (condition (handler-case
                          (impeller:with-impeller-handles
                              ((context :context (ffi:impeller-context-create-metal-new
                                                  (1+ ffi:+impeller-version+))))
                            (setf *sink* context
                                  body-ran t)
                            nil)
                        (impeller:impeller-call-error (condition) condition))))
      (ok (typep condition 'impeller:impeller-call-error)
          "the constructor gives NULL, and that is impeller-call-error")
      (ok (typep condition 'impeller:impeller-error))
      (ok (typep condition 'error))
      (ok (not body-ran) "the body does not run")
      (when (typep condition 'impeller:impeller-call-error)
        (ok (equal "ImpellerContextCreateMetalNew" (impeller:impeller-call-error-function condition))
            "the condition names the C function of the form")
        (ok (search "ImpellerContextCreateMetalNew" (princ-to-string condition))
            "and so does its report")))
    (setf *released* '())
    (let ((body-ran nil))
      (ok (eq :refused
              (handler-case
                  (impeller:with-impeller-handles
                      ((typography :typography-context (new-typography-context))
                       (context :context (progn
                                           (register-probe-font typography 6)
                                           (ffi:impeller-context-create-metal-new
                                            (1+ ffi:+impeller-version+)))))
                    (setf *sink* context
                          body-ran t))
                (impeller:impeller-call-error (condition)
                  (setf *sink* (impeller:impeller-call-error-function condition))
                  :refused))))
      (ok (not body-ran))
      (ok (stringp *sink*) "the function of the condition is a string whatever the form is")
      (ok (equal '(6) (released 1)) "the handles made before the one that failed are released"))))

(deftest handle-types-are-those-of-the-header
  (dolist (type '(:context :display-list :display-list-builder :paint :color-filter :color-source
                  :image-filter :mask-filter :typography-context :paragraph :paragraph-builder
                  :paragraph-style :line-metrics :glyph-info :path :path-builder :surface :texture
                  :vulkan-swapchain :fragment-program))
    (ok (handler-case
            (consp (macroexpand-1 `(impeller:with-impeller-handles ((handle ,type (make-it))) handle)))
          (error () nil))
        (format nil "~S is a handle type" type)))
  (ok (signals (setf *sink* (macroexpand-1 '(impeller:with-impeller-handles ((handle :window (make-it)))
                                             handle)))
          'error)
      "a type the header does not have is an error when the macro is expanded")
  (ok (signals (setf *sink* (macroexpand-1 '(impeller:with-impeller-handles ((handle (make-it))) handle)))
          'error)
      "so is a binding without a type"))
