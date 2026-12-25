(in-package #:cl-stack-impeller/tests)

;;; The generated bindings against the vendored header: what is bound, what is
;;; not, how names, constants and structs come out, and that the committed file
;;; is what the generator writes.

(deftest vendored-header-is-the-pinned-one
  (ok (equal '("impeller.h")
             (mapcar #'file-namestring
                     (directory (merge-pathnames "*.h" (system-file "vendor/impeller/include/")))))
      "one header: impeller.h")
  (ok (probe-file (system-file "vendor/impeller/ORIGIN")) "the origin travels with the header")
  (ok (equal *bound-headers* (gen:bound-headers)) "the generator binds the header of the contract")
  (ok (not (eq (gen:bound-headers) (gen:bound-headers))) "a fresh list each call")
  (let ((prototypes (header-prototypes)))
    (ok (= 176 (length prototypes)) "the header declares 176 functions: the library exports as many")
    (ok (null (c-names-of-kind :variadic)) "none of them is variadic")
    (ok (null (c-names-of-kind :va-list)) "none takes a va_list")
    (ok (= 176 (length (fixed-c-names))))
    (ok (= 176 (length (remove-duplicates (mapcar #'car prototypes) :test #'string=)))
        "no name is declared twice")
    (ok (equal '("ImpellerGetVersion" "ImpellerContextCreateOpenGLESNew" "ImpellerContextCreateMetalNew")
               (subseq (fixed-c-names) 0 3))
        "header order")
    (ok (equal "ImpellerGlyphInfoGetTextDirection" (first (last (fixed-c-names)))))
    (ok (eq :fixed (cdr (assoc "ImpellerGetVersion" prototypes :test #'string=)))
        "a prototype with an empty parameter list")
    (ok (eq :fixed (cdr (assoc "ImpellerParagraphCreateGlyphInfoAtCodeUnitIndexNew" prototypes
                               :test #'string=)))
        "a prototype whose name is on its third line")
    (ok (every (lambda (prototype) (prefix-p "Impeller" (car prototype))) prototypes)
        "the macros that only spell IMPELLER_EXPORT are not prototypes")))

(deftest no-variadic-prototype-is-bound
  (let ((bound (bound-c-names)))
    (ok (consp bound))
    (ok (probe-file (system-file "src/bindings.lisp")) "the generated file is committed")
    (ok (null (intersection bound (unbound-c-names) :test #'string=))
        "nothing variadic is in (impeller-bindings)")
    (dolist (name '("IMPELLER-MAKE-VERSION" "IMPELLER-VERSION-GET-VARIANT" "IMPELLER-VERSION-GET-MAJOR"
                    "IMPELLER-DEFINE-HANDLE" "IMPELLER-INTERNAL-HANDLE-NAME"
                    "IMPELLER-CALLBACK" "IMPELLER-PROC-ADDRESS-CALLBACK"))
      (ok (null (ffi-symbol name))
          (format nil "~A is a macro or a callback type, not a function: not bound" name)))))

(deftest every-fixed-prototype-is-bound-and-resolves
  (let ((bindings (ffi:impeller-bindings)))
    (ok (equal (fixed-c-names) (mapcar #'car bindings))
        "(impeller-bindings) lists exactly the fixed-arity prototypes, in header order")
    (ok (every (lambda (binding)
                 (let ((symbol (cdr binding)))
                   (and (symbolp symbol)
                        (eq symbol (ffi-symbol (symbol-name symbol)))
                        (fboundp symbol)
                        (not (macro-function symbol)))))
               bindings)
        "each is an exported function of cl-stack-impeller.ffi")
    (ok (every (lambda (binding) (string= (lisp-name (car binding)) (symbol-name (cdr binding))))
               bindings)
        "each is named by the name rule")
    (let ((unresolved (remove-if #'cffi:foreign-symbol-pointer (mapcar #'car bindings))))
      (ok (null unresolved)
          (format nil "each resolves in the loaded library~@[; missing: ~{~A~^ ~}~]" unresolved)))
    (ok (not (eq bindings (ffi:impeller-bindings))) "a fresh list each call")))

(deftest ffi-exports-are-all-accounted-for
  (let ((generated (mapcar #'cdr (ffi:impeller-bindings)))
        (stray '()))
    (do-external-symbols (symbol '#:cl-stack-impeller.ffi)
      (when (and (fboundp symbol)
                 (not (member symbol generated))
                 (not (member symbol '(ffi:impeller-bindings ffi:impeller-header-version))))
        (push symbol stray)))
    (ok (null stray)
        (format nil "every exported function is a binding listed in (impeller-bindings)~@[; stray: ~{~A~^ ~}~]"
                stray))))

(deftest lisp-names-follow-the-rule
  (let ((bindings (ffi:impeller-bindings)))
    (loop for (c-name lisp-name)
            in '(("ImpellerGetVersion" "IMPELLER-GET-VERSION")
                 ("ImpellerContextCreateOpenGLESNew" "IMPELLER-CONTEXT-CREATE-OPEN-GLES-NEW")
                 ("ImpellerContextCreateVulkanNew" "IMPELLER-CONTEXT-CREATE-VULKAN-NEW")
                 ("ImpellerContextGetVulkanInfo" "IMPELLER-CONTEXT-GET-VULKAN-INFO")
                 ("ImpellerSurfaceCreateWrappedFBONew" "IMPELLER-SURFACE-CREATE-WRAPPED-FBO-NEW")
                 ("ImpellerSurfaceDrawDisplayList" "IMPELLER-SURFACE-DRAW-DISPLAY-LIST")
                 ("ImpellerTextureGetOpenGLHandle" "IMPELLER-TEXTURE-GET-OPEN-GL-HANDLE")
                 ("ImpellerTextureCreateWithOpenGLTextureHandleNew"
                  "IMPELLER-TEXTURE-CREATE-WITH-OPEN-GL-TEXTURE-HANDLE-NEW")
                 ("ImpellerPaintSetColor" "IMPELLER-PAINT-SET-COLOR")
                 ("ImpellerDisplayListBuilderDrawRect" "IMPELLER-DISPLAY-LIST-BUILDER-DRAW-RECT")
                 ("ImpellerDisplayListBuilderCreateDisplayListNew"
                  "IMPELLER-DISPLAY-LIST-BUILDER-CREATE-DISPLAY-LIST-NEW")
                 ("ImpellerParagraphBuilderAddText" "IMPELLER-PARAGRAPH-BUILDER-ADD-TEXT")
                 ("ImpellerParagraphCreateGlyphInfoAtCodeUnitIndexNew"
                  "IMPELLER-PARAGRAPH-CREATE-GLYPH-INFO-AT-CODE-UNIT-INDEX-NEW")
                 ("ImpellerLineMetricsIsHardbreak" "IMPELLER-LINE-METRICS-IS-HARDBREAK")
                 ("ImpellerGlyphInfoGetTextDirection" "IMPELLER-GLYPH-INFO-GET-TEXT-DIRECTION"))
          for symbol = (cdr (assoc c-name bindings :test #'string=))
          do (ok (and symbol (string= lisp-name (symbol-name symbol)))
                 (format nil "~A is ~A" c-name lisp-name)))))

(deftest constants-match-the-header
  (let ((members (header-enum-members)))
    (ok (= 84 (length members)) "the 17 enums of the header have 84 members")
    (ok (equal '("kImpellerFillTypeNonZero" . 0) (first members)))
    (ok (equal '("kImpellerTextDecorationStyleWavy" . 4) (first (last members))))
    (let ((wrong (loop for (c-name . value) in members
                       for symbol = (ffi-symbol (constant-symbol-name c-name))
                       unless (and symbol (constantp symbol) (eql value (symbol-value symbol)))
                         collect c-name)))
      (ok (null wrong)
          (format nil "every enum member is an exported constant with the header's value~@[; wrong: ~{~A~^ ~}~]"
                  wrong)))
    (loop for (name value)
            in '(("+IMPELLER-FILL-TYPE-ODD+" 1)
                 ("+IMPELLER-CLIP-OPERATION-INTERSECT+" 1)
                 ("+IMPELLER-BLEND-MODE-SOURCE-OVER+" 3)
                 ("+IMPELLER-BLEND-MODE-SOURCE-A-TOP+" 9)
                 ("+IMPELLER-BLEND-MODE-LUMINOSITY+" 28)
                 ("+IMPELLER-DRAW-STYLE-STROKE-AND-FILL+" 2)
                 ("+IMPELLER-PIXEL-FORMAT-RGBA8888+" 0)
                 ("+IMPELLER-TEXTURE-SAMPLING-NEAREST-NEIGHBOR+" 0)
                 ("+IMPELLER-COLOR-SPACE-SRGB+" 0)
                 ("+IMPELLER-COLOR-SPACE-EXTENDED-SRGB+" 1)
                 ("+IMPELLER-COLOR-SPACE-DISPLAY-P3+" 2)
                 ("+IMPELLER-FONT-WEIGHT100+" 0)
                 ("+IMPELLER-FONT-WEIGHT400+" 3)
                 ("+IMPELLER-FONT-WEIGHT900+" 8)
                 ("+IMPELLER-TEXT-ALIGNMENT-END+" 5)
                 ("+IMPELLER-TEXT-DIRECTION-RTL+" 0)
                 ("+IMPELLER-TEXT-DIRECTION-LTR+" 1)
                 ("+IMPELLER-TEXT-DECORATION-TYPE-NONE+" 0)
                 ("+IMPELLER-TEXT-DECORATION-TYPE-UNDERLINE+" 1)
                 ("+IMPELLER-TEXT-DECORATION-TYPE-OVERLINE+" 2)
                 ("+IMPELLER-TEXT-DECORATION-TYPE-LINE-THROUGH+" 4)
                 ("+IMPELLER-TEXT-DECORATION-STYLE-WAVY+" 4)
                 ("+IMPELLER-VERSION-VARIANT+" 1)
                 ("+IMPELLER-VERSION-MAJOR+" 1)
                 ("+IMPELLER-VERSION-MINOR+" 4)
                 ("+IMPELLER-VERSION-PATCH+" 0)
                 ("+IMPELLER-VERSION+" #x20404000))
          for symbol = (ffi-symbol name)
          do (ok (and symbol (constantp symbol) (eql value (symbol-value symbol)))
                 (format nil "~A is ~D" name value)))
    (ok (eql (packed-version (header-integer-macro "impeller.h" "IMPELLER_VERSION_VARIANT")
                             (header-integer-macro "impeller.h" "IMPELLER_VERSION_MAJOR")
                             (header-integer-macro "impeller.h" "IMPELLER_VERSION_MINOR")
                             (header-integer-macro "impeller.h" "IMPELLER_VERSION_PATCH"))
             (symbol-value (ffi-symbol "+IMPELLER-VERSION+")))
        "+impeller-version+ is the header's four version numbers, packed as IMPELLER_MAKE_VERSION packs them")
    (ok (= 89 (length (ffi-constants)))
        "the constants are the 84 enum members, the four version numbers and +impeller-version+")
    (dolist (name '("+KIMPELLER-FILL-TYPE-ODD+" "+K-IMPELLER-FILL-TYPE-ODD+" "+KIMPELLERFILLTYPEODD+"
                    "+IMPELLER-EXPORT+" "+IMPELLER-EXTERN-C+" "+IMPELLER-NODISCARD+"
                    "+IMPELLER-MAKE-VERSION+" "+IMPELLER-VERSION-GET-PATCH+"
                    "+FLUTTER-IMPELLER-TOOLKIT-INTEROP-IMPELLER-H-+"))
      (ok (null (ffi-symbol name)) (format nil "no ~A" name)))))

(defparameter *struct-layouts*
  ;; (name size alignment (slot offset)...), from the header, for a 64-bit ABI
  ;; with natural alignment.
  '(("IMPELLER-RECT" 16 4 (:x 0) (:y 4) (:width 8) (:height 12))
    ("IMPELLER-POINT" 8 4 (:x 0) (:y 4))
    ("IMPELLER-SIZE" 8 4 (:width 0) (:height 4))
    ("IMPELLER-I-SIZE" 16 8 (:width 0) (:height 8))
    ("IMPELLER-RANGE" 16 8 (:start 0) (:end 8))
    ("IMPELLER-MATRIX" 64 4 (:m 0))
    ("IMPELLER-COLOR-MATRIX" 80 4 (:m 0))
    ("IMPELLER-ROUNDING-RADII" 32 4 (:top-left 0) (:bottom-left 8) (:top-right 16) (:bottom-right 24))
    ("IMPELLER-COLOR" 20 4 (:red 0) (:green 4) (:blue 8) (:alpha 12) (:color-space 16))
    ("IMPELLER-TEXTURE-DESCRIPTOR" 32 8 (:pixel-format 0) (:size 8) (:mip-count 24))
    ("IMPELLER-MAPPING" 24 8 (:data 0) (:length 8) (:on-release 16))
    ("IMPELLER-CONTEXT-VULKAN-SETTINGS" 24 8
     (:user-data 0) (:proc-address-callback 8) (:enable-vulkan-validation 16))
    ("IMPELLER-CONTEXT-VULKAN-INFO" 32 8
     (:vk-instance 0) (:vk-physical-device 8) (:vk-logical-device 16)
     (:graphics-queue-family-index 24) (:graphics-queue-index 28))
    ("IMPELLER-TEXT-DECORATION" 32 4 (:types 0) (:color 4) (:style 24) (:thickness-multiplier 28)))
  "The 14 structs of the header that have members.")

(deftest struct-layouts-are-the-c-layouts
  (loop for (name size alignment . slots) in *struct-layouts*
        for symbol = (ffi-symbol name)
        do (ok symbol (format nil "~A is exported" name))
           (when symbol
             (let ((type (list :struct symbol)))
               (ok (= size (cffi:foreign-type-size type)) (format nil "~A is ~D bytes" name size))
               (ok (= alignment (cffi:foreign-type-alignment type))
                   (format nil "~A is aligned to ~D" name alignment))
               (ok (null (set-exclusive-or (mapcar #'first slots) (cffi:foreign-slot-names type)))
                   (format nil "~A has the slots ~{~S~^ ~} and no other" name (mapcar #'first slots)))
               (ok (every (lambda (slot)
                            (eql (second slot) (cffi:foreign-slot-offset type (first slot))))
                          slots)
                   (format nil "~A has them at ~{~D~^ ~}" name (mapcar #'second slots))))))
  (ok (= 14 (length *struct-layouts*)))
  (ok (= 16 (cffi:foreign-slot-count '(:struct ffi:impeller-matrix) :m)) "float m[16]")
  (ok (= 20 (cffi:foreign-slot-count '(:struct ffi:impeller-color-matrix) :m)) "float m[20]"))

(deftest struct-slots-read-as-lisp-values
  (cffi:with-foreign-object (settings '(:struct ffi:impeller-context-vulkan-settings))
    (dotimes (index 24) (setf (cffi:mem-aref settings :uint8 index) 0))
    (ok (eq nil (slot settings '(:struct ffi:impeller-context-vulkan-settings)
                      :enable-vulkan-validation))
        "a C bool member reads as NIL")
    (set-slots settings '(:struct ffi:impeller-context-vulkan-settings) :enable-vulkan-validation t)
    (ok (= 1 (cffi:mem-aref settings :uint8 16)) "and T is stored as one byte")
    (ok (= 0 (cffi:mem-aref settings :uint8 17)) "one byte only")
    (progn
      (setf (cffi:mem-aref settings :uint8 16) 0
            (cffi:mem-aref settings :uint8 17) 1)
      (ok (eq nil (slot settings '(:struct ffi:impeller-context-vulkan-settings)
                        :enable-vulkan-validation))
          "and read from one byte: the byte after it is not part of it"))
    (ok (cffi:pointerp (slot settings '(:struct ffi:impeller-context-vulkan-settings) :user-data))
        "a pointer member is a pointer"))
  (cffi:with-foreign-object (color '(:struct ffi:impeller-color))
    (set-color color 0.25 0.5 0.75 1.0)
    (ok (equal '(0.25 0.5 0.75 1.0) (loop for index below 4 collect (cffi:mem-aref color :float index)))
        "float members")
    (ok (eql 0 (slot color '(:struct ffi:impeller-color) :color-space)) "an enum member is an integer"))
  (cffi:with-foreign-object (size '(:struct ffi:impeller-i-size))
    (set-slots size '(:struct ffi:impeller-i-size) :width (- (expt 2 40)) :height (expt 2 40))
    (ok (eql (- (expt 2 40)) (cffi:mem-aref size :int64 0)) "int64_t members are signed and 64 bits wide")
    (ok (eql (expt 2 40) (slot size '(:struct ffi:impeller-i-size) :height))))
  (cffi:with-foreign-object (radii '(:struct ffi:impeller-rounding-radii))
    (dotimes (index 8) (setf (cffi:mem-aref radii :float index) (float index)))
    (let ((corner (cffi:foreign-slot-pointer radii '(:struct ffi:impeller-rounding-radii) :top-right)))
      (ok (equal '(4.0 5.0)
                 (list (slot corner '(:struct ffi:impeller-point) :x)
                       (slot corner '(:struct ffi:impeller-point) :y)))
          "a member of struct type is that struct in place"))))

(deftest the-library-reads-the-structs-as-the-bindings-write-them
  (impeller:with-impeller-float-traps
    (impeller:with-impeller-handles ((builder :path-builder (ffi:impeller-path-builder-new)))
      (cffi:with-foreign-objects ((rect '(:struct ffi:impeller-rect))
                                  (bounds '(:struct ffi:impeller-rect)))
        (ffi:impeller-path-builder-add-rect builder (set-rect rect 10.0 20.0 30.0 40.0))
        (impeller:with-impeller-handles
            ((path :path (ffi:impeller-path-builder-copy-path-new
                          builder ffi:+impeller-fill-type-non-zero+)))
          (set-rect bounds -1.0 -1.0 -1.0 -1.0)
          (ffi:impeller-path-get-bounds path bounds)
          (ok (equal '(10.0 20.0 30.0 40.0)
                     (loop for index below 4 collect (cffi:mem-aref bounds :float index)))
              "ImpellerRect: a rectangle added to a path is that path's bounds, as four floats in the header's order")
          (ok (equal '(10.0 20.0 30.0 40.0) (rect-list bounds)) "and through the slots"))))
    (impeller:with-impeller-handles ((builder :path-builder (ffi:impeller-path-builder-new)))
      (cffi:with-foreign-objects ((point '(:struct ffi:impeller-point))
                                  (bounds '(:struct ffi:impeller-rect)))
        (ffi:impeller-path-builder-move-to
         builder (set-slots point '(:struct ffi:impeller-point) :x 5.0 :y 7.0))
        (ffi:impeller-path-builder-line-to
         builder (set-slots point '(:struct ffi:impeller-point) :x 25.0 :y 37.0))
        (impeller:with-impeller-handles
            ((path :path (ffi:impeller-path-builder-take-path-new
                          builder ffi:+impeller-fill-type-odd+)))
          (ffi:impeller-path-get-bounds path bounds)
          (ok (equal '(5.0 7.0 20.0 30.0)
                     (loop for index below 4 collect (cffi:mem-aref bounds :float index)))
              "ImpellerPoint: a line from 5,7 to 25,37 has the bounds 5 7 20 30"))))
    (impeller:with-impeller-handles
        ((builder :display-list-builder (ffi:impeller-display-list-builder-new (cffi:null-pointer))))
      (cffi:with-foreign-object (matrix '(:struct ffi:impeller-matrix))
        (dotimes (index 16) (setf (cffi:mem-aref matrix :float index) -1.0))
        (ok (eql 1 (ffi:impeller-display-list-builder-get-save-count builder)) "a uint32_t result")
        (ffi:impeller-display-list-builder-save builder)
        (ok (eql 2 (ffi:impeller-display-list-builder-get-save-count builder)))
        (ffi:impeller-display-list-builder-translate builder 30.0 40.0)
        (ffi:impeller-display-list-builder-scale builder 2.0 3.0)
        (ffi:impeller-display-list-builder-get-transform builder matrix)
        (ok (equal '(2.0 0.0 0.0 0.0  0.0 3.0 0.0 0.0  0.0 0.0 1.0 0.0  30.0 40.0 0.0 1.0)
                   (loop for index below 16
                         collect (cffi:mem-aref
                                  (cffi:foreign-slot-pointer matrix '(:struct ffi:impeller-matrix) :m)
                                  :float index)))
            "ImpellerMatrix: translate 30 40 then scale 2 3, column-major")))
    (ok (cffi:null-pointer-p (ffi:impeller-context-create-metal-new ffi:+impeller-version+))
        "a constructor that fails gives a null pointer: the Windows library has no Metal")))

(deftest committed-bindings-are-what-the-generator-writes
  (ok (uiop:pathname-equal (system-file "src/bindings.lisp") (gen:bindings-file)))
  (ok (uiop:pathname-equal (system-file "vendor/impeller/include/") (gen:include-directory)))
  (let ((generated (with-output-to-string (out) (gen:generate-bindings :stream out)))
        (committed (uiop:read-file-string (gen:bindings-file) :external-format :utf-8)))
    (ok (plusp (length generated)))
    (ok (string= generated committed)
        "src/bindings.lisp is byte for byte the generator's output for the vendored header")
    (ok (not (find #\Return committed)) "the generated file has LF line ends")
    (ok (string= generated (with-output-to-string (out) (gen:generate-bindings :stream out)))
        "the generator is deterministic")
    (ok (every (lambda (name) (search (quoted name) generated)) (fixed-c-names))
        "every bound C function is named by a string literal")
    (ok (search (quoted "1.4.0") generated) "the header version is recorded")))

(defparameter *probe-header*
  '("impeller_probe.h"
    "#define IMPELLER_EXPORT __declspec(dllexport)"
    "#define IMPELLER_NULLABLE"
    "#define IMPELLER_NONNULL"
    "#define IMPELLER_NODISCARD"
    "#define IMPELLER_VERSION_VARIANT 3"
    "#define IMPELLER_VERSION_MAJOR 9"
    "#define IMPELLER_VERSION_MINOR 8"
    "#define IMPELLER_VERSION_PATCH 7"
    "#define IMPELLER_PROBE_NAME \"probe\""
    "#define IMPELLER_PROBE_MASK(x) (1u << (x))"
    "#define IMPELLER_DEFINE_HANDLE(handle) \\"
    "  typedef struct handle##_ * handle;"
    "IMPELLER_DEFINE_HANDLE(ImpellerProbe);"
    "typedef void (*ImpellerProbeCallback)(void* IMPELLER_NULLABLE user_data);"
    "typedef enum ImpellerProbeKind {"
    "  kImpellerProbeKindOne = 4,  // a comment"
    "  kImpellerProbeKindTwo,"
    "  kImpellerProbeKindRGBA = 1 << 5,"
    "} ImpellerProbeKind;"
    "typedef struct ImpellerProbePair {"
    "  int first;"
    "  /// A comment."
    "  float second_value;"
    "  bool is_set;"
    "} ImpellerProbePair;"
    "// IMPELLER_EXPORT int ImpellerProbeInLineComment(int value);"
    "/* IMPELLER_EXPORT int ImpellerProbeInBlockComment(int value); */"
    "IMPELLER_EXPORT IMPELLER_NODISCARD ImpellerProbe IMPELLER_NULLABLE"
    "ImpellerProbeNew();"
    "IMPELLER_EXPORT"
    "bool ImpellerProbeFixed(ImpellerProbe IMPELLER_NONNULL probe,"
    "                        const ImpellerProbePair* IMPELLER_NONNULL pair,"
    "                        ImpellerProbeKind kind,"
    "                        ImpellerProbeCallback IMPELLER_NULLABLE callback,"
    "                        const char* IMPELLER_NULLABLE name,"
    "                        const uint8_t* IMPELLER_NONNULL data,"
    "                        uint64_t length);"
    "IMPELLER_EXPORT"
    "void ImpellerProbeVariadic(ImpellerProbe IMPELLER_NONNULL probe, const char* IMPELLER_NONNULL format, ...);"
    "IMPELLER_EXPORT"
    "void ImpellerProbeSpread(ImpellerProbe IMPELLER_NONNULL probe,"
    "                         const char* IMPELLER_NONNULL format,"
    "                         ...);"
    "IMPELLER_EXPORT"
    "void ImpellerProbeList(ImpellerProbe IMPELLER_NONNULL probe, const char* IMPELLER_NONNULL format, va_list arguments);")
  "A header the generator has never seen: its rules decide, not a list of names.")

(deftest generator-skips-variadics-by-rule-not-by-list
  (call-with-include-directory
   (list *probe-header*)
   (lambda (directory)
     (let ((generated (generated-text directory "impeller_probe.h")))
       (ok (search (quoted "ImpellerProbeNew") generated) "a prototype with no parameters is bound")
       (ok (search (quoted "ImpellerProbeFixed") generated) "one that runs over several lines too")
       (ok (not (search "ImpellerProbeVariadic" generated)) "the variadic prototype is not")
       (ok (not (search "ImpellerProbeSpread" generated)) "nor one whose ellipsis is on a later line")
       (ok (not (search "ImpellerProbeList" generated)) "nor one that takes a va_list")
       (ok (not (search "ImpellerProbeInLineComment" generated)) "a prototype in a comment is no prototype")
       (ok (not (search "ImpellerProbeInBlockComment" generated)))
       (ok (search "impeller-probe-new" generated :test #'char-equal))
       (ok (search "impeller-probe-fixed" generated :test #'char-equal))
       (ok (search "+impeller-probe-kind-one+" generated :test #'char-equal)
           "an enum member becomes a constant, without its k")
       (ok (search "+impeller-probe-kind-two+" generated :test #'char-equal))
       (ok (search "+impeller-probe-kind-rgba+" generated :test #'char-equal))
       (ok (not (search "+kimpeller" generated :test #'char-equal)) "the k is not part of the name")
       (ok (not (search "+k-impeller" generated :test #'char-equal)))
       (ok (not (search "+impeller-probe-name+" generated :test #'char-equal)) "a string macro is no constant")
       (ok (not (search "+impeller-probe-mask+" generated :test #'char-equal)) "nor a function-like macro")
       (ok (not (search "+impeller-export+" generated :test #'char-equal)) "nor a macro that is not an integer")
       (ok (not (search "+impeller-nullable+" generated :test #'char-equal)) "nor an empty one")
       (ok (search "impeller-probe-pair" generated :test #'char-equal) "a struct with members is defined")
       (ok (search ":second-value" generated :test #'char-equal) "its members are keywords by the name rule")
       (ok (search ":is-set" generated :test #'char-equal))
       (ok (search (quoted "9.8.7") generated) "the version of this header is recorded")
       (ok (search (princ-to-string (packed-version 3 9 8 7)) generated)
           "and +impeller-version+ is packed from its four numbers")
       (ok (not (search (quoted "ImpellerGetVersion") generated))
           "nothing comes from anywhere but the given directory")))))

(deftest generator-refuses-what-it-does-not-know
  (flet ((refused-p (&rest lines)
           (call-with-include-directory
            (list (append *probe-header* lines))
            (lambda (directory)
              (handler-case (progn (setf *sink* (generated-text directory "impeller_probe.h")) nil)
                (error () t))))))
    (ok (not (refused-p)) "the probe header itself is accepted")
    (ok (not (refused-p "IMPELLER_EXPORT" "float ImpellerProbeMore(ImpellerProbe IMPELLER_NONNULL probe, size_t index);"))
        "and with one more prototype of known types")
    (ok (refused-p "IMPELLER_EXPORT" "int ImpellerProbeUnknown(ImpellerMystery mystery);")
        "a parameter type the header does not define is an error: nothing is guessed")
    (ok (refused-p "IMPELLER_EXPORT" "ImpellerMystery ImpellerProbeUnknownResult(int value);")
        "a result type the header does not define is an error")
    (ok (refused-p "IMPELLER_EXPORT" "void ImpellerProbeByValue(ImpellerProbePair pair);")
        "a struct passed by value is an error")
    (ok (refused-p "IMPELLER_EXPORT" "ImpellerProbePair ImpellerProbeReturnsStruct(int value);")
        "a struct returned by value is an error")
    (ok (refused-p "IMPELLER_EXPORT" "void ImpellerProbeFixed(int value);")
        "two prototypes of one name are an error")))

(deftest generator-needs-the-version-of-the-header
  (call-with-include-directory
   '(("impeller_bare.h"
      "IMPELLER_EXPORT"
      "int ImpellerBare(int value);"))
   (lambda (directory)
     (ok (signals (setf *sink* (generated-text directory "impeller_bare.h")) 'error)
         "a header without the IMPELLER_VERSION_* macros is an error"))))
