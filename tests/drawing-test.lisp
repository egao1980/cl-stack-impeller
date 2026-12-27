(in-package #:cl-stack-impeller/tests)

;;; SAVE-LAYER and GLYPH-BOUNDS (cl-stack-impeller#5). No window is needed.

(deftest a-layer-without-bounds-is-refused-before-the-call
  ;; The C function reads a NULL bounds: a memory fault, not a condition.
  (impeller:with-impeller-handles
      ((builder :display-list-builder
                (ffi:impeller-display-list-builder-new (cffi:null-pointer))))
    (dolist (bounds (list nil (cffi:null-pointer)))
      (let ((condition (handler-case (impeller:save-layer builder bounds)
                         (impeller:impeller-null-argument (condition) condition))))
        (ok (typep condition 'impeller:impeller-error))
        (ok (equal "ImpellerDisplayListBuilderSaveLayer"
                   (impeller:impeller-null-argument-function condition)))
        (ok (equal "bounds" (impeller:impeller-null-argument-parameter condition)))
        (ok (search "bounds" (princ-to-string condition)))))
    (ok (eql 1 (ffi:impeller-display-list-builder-get-save-count builder))
        "nothing was saved")))

(deftest a-layer-with-bounds-is-saved
  (impeller:with-impeller-handles
      ((builder :display-list-builder
                (ffi:impeller-display-list-builder-new (cffi:null-pointer)))
       (paint :paint (ffi:impeller-paint-new)))
    (cffi:with-foreign-object (rect '(:struct ffi:impeller-rect))
      (set-rect rect 0.0 0.0 40.0 40.0)
      (impeller:save-layer builder rect)
      (ok (eql 2 (ffi:impeller-display-list-builder-get-save-count builder))
          "without paint and backdrop")
      (impeller:save-layer builder rect :paint paint)
      (ok (eql 3 (ffi:impeller-display-list-builder-get-save-count builder)) "with a paint"))))

(deftest glyph-bounds-are-the-right-way-round
  (impeller:with-impeller-float-traps
    (impeller:with-impeller-handles ((paragraph :paragraph (make-paragraph 2000.0)))
      (let ((line-height (ffi:impeller-paragraph-get-height paragraph)))
        (flet ((bounds (index)
                 (impeller:with-impeller-handles
                     ((glyph :glyph-info
                             (ffi:impeller-paragraph-create-glyph-info-at-code-unit-index-new
                              paragraph index)))
                   (multiple-value-list (impeller:glyph-bounds glyph)))))
          (destructuring-bind (across down width height) (bounds 21)
            (ok (> across 200.0) "letter 21 of one line is far to the right")
            (ok (< -1.0 down (/ line-height 4)) "and at the top")
            (ok (plusp width))
            (ok (< 0.0 height (+ line-height 1.0)))
            (ok (eql 21 (getf (glyph-at-point paragraph (+ across (/ width 2)) (+ down (/ height 2)))
                              :begin))
                "the glyph at the centre of its box is the same one"))
          (ok (< (first (bounds 0)) (first (bounds 19)) (first (bounds 21)))
              "text runs across in index order"))))))
