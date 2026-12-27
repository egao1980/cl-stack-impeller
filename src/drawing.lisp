(in-package #:cl-stack-impeller)

;;; Two calls of the C interface that are easy to get wrong, made safe. They mask
;;; float traps themselves.

(defun save-layer (builder bounds &key paint backdrop)
  "ImpellerDisplayListBuilderSaveLayer: start an offscreen layer of the display
list builder BUILDER. IMPELLER-DISPLAY-LIST-BUILDER-RESTORE composites it.
BOUNDS, a pointer to an ImpellerRect, is required: the C function reads it
unchecked, and NULL is a memory fault. NIL or NULL is IMPELLER-NULL-ARGUMENT here,
and Impeller is not called. PAINT and BACKDROP are handles or NIL."
  (when (or (null bounds) (cffi:null-pointer-p bounds))
    (error 'impeller-null-argument :function "ImpellerDisplayListBuilderSaveLayer"
                                   :parameter "bounds"))
  (with-impeller-float-traps
    (cl-stack-impeller.ffi:impeller-display-list-builder-save-layer
     builder bounds (or paint (cffi:null-pointer)) (or backdrop (cffi:null-pointer)))))

(defun glyph-bounds (glyph-info)
  "The box of GLYPH-INFO's grapheme cluster in its paragraph, as four values:
distance across, distance down, width, height.
ImpellerGlyphInfoGetGraphemeClusterBounds of 1.4.0 fills its rect with the two
origins exchanged (x holds the distance down); this reader puts them right."
  (cffi:with-foreign-object (box '(:struct cl-stack-impeller.ffi:impeller-rect))
    (with-impeller-float-traps (cl-stack-impeller.ffi:impeller-glyph-info-get-grapheme-cluster-bounds glyph-info box))
    (flet ((member-value (name)
             (cffi:foreign-slot-value box '(:struct cl-stack-impeller.ffi:impeller-rect) name)))
      (values (member-value :y) (member-value :x) (member-value :width) (member-value :height)))))
