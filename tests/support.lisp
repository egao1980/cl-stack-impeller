(in-package #:cl-stack-impeller/tests)

;;; Helpers of the contract tests (slice UI1). They use public symbols only:
;;; cl-stack-impeller, cl-stack-impeller.ffi, cl-stack-impeller.generator, and
;;; cl-stack-sdl3 / cl-stack-sdl3.ffi for the window and the GL context. What the
;;; header says is read here from the vendored header itself, never from the
;;; generator.

(defparameter *supported-platforms* '("windows-amd64")
  "The pairs cl-stack-impeller ships an overlay for in this slice.")

(defparameter *bound-headers* '("impeller.h")
  "The headers the binding covers, in binding order.")

(defparameter *text* "Impeller from SBCL — Привет, 日本語, مرحبا"
  "The paragraph of the acceptance row: 39 characters, all in the basic plane,
so a character index is a UTF-16 code unit index. The dash is 3 octets of
UTF-8 and each Cyrillic letter 2: an octet index is another number.")

(defvar *zero* 0d0
  "A zero the compiler cannot fold, for the float-trap test.")

(defvar *sink* nil
  "Where a test stores a value it does not use, so that the call cannot be dropped.")

(defun system-file (relative)
  (asdf:system-relative-pathname "cl-stack-impeller" relative))

;;; --- the vendored header, read by the tests themselves ---

(defun header-file (name)
  (system-file (format nil "vendor/impeller/include/~A" name)))

(defun strip-comments (text)
  "TEXT without C comments and carriage returns. String literals are copied."
  (with-output-to-string (out)
    (let ((index 0) (end (length text)))
      (flet ((at-p (string)
               (let ((stop (+ index (length string))))
                 (and (<= stop end) (string= string text :start2 index :end2 stop)))))
        (loop while (< index end)
              do (let ((char (char text index)))
                   (cond ((char= char #\Return) (incf index))
                         ((at-p "/*")
                          (let ((close (search "*/" text :start2 (+ index 2))))
                            (write-char #\Space out)
                            (setf index (if close (+ close 2) end))))
                         ((at-p "//")
                          (setf index (or (position #\Newline text :start index) end)))
                         ((char= char #\")
                          (let ((close (loop for scan = (1+ index) then (1+ scan)
                                             while (< scan end)
                                             do (case (char text scan)
                                                  (#\\ (incf scan))
                                                  (#\" (return scan)))
                                             finally (return (1- end)))))
                            (write-string text out :start index :end (1+ close))
                            (setf index (1+ close))))
                         (t (write-char char out) (incf index)))))))))

(defun strip-directives (text)
  "TEXT without its preprocessor lines, a line continued with a backslash included."
  (with-output-to-string (out)
    (let ((continued nil))
      (dolist (line (uiop:split-string text :separator '(#\Newline)))
        (let* ((trimmed (string-trim '(#\Space #\Tab) line))
               (directive (or continued (uiop:string-prefix-p "#" trimmed))))
          (setf continued (and directive (uiop:string-suffix-p trimmed "\\")))
          (unless directive
            (write-string line out))
          (write-char #\Newline out))))))

(defun header-text (name)
  (strip-comments (uiop:read-file-string (header-file name) :external-format :utf-8)))

(defun c-name-char-p (char)
  (or (alphanumericp char) (char= char #\_)))

(defun prefix-p (prefix string)
  (and (<= (length prefix) (length string))
       (string= prefix string :end2 (length prefix))))

(defun declared-prototypes (name)
  "Every IMPELLER_EXPORT prototype of header NAME as (C-NAME . KIND), in header
order. KIND is :variadic (an ellipsis), :va-list (a va_list parameter) or
:fixed. A prototype may run over several lines."
  (let ((text (strip-directives (header-text name))) (marker "IMPELLER_EXPORT"))
    (loop for start = (search marker text) then (search marker text :start2 end)
          while start
          for end = (position #\; text :start start)
          collect (let* ((statement (subseq text start end))
                         (paren (position #\( statement))
                         (last (position-if #'c-name-char-p statement :end paren :from-end t))
                         (first (position-if-not #'c-name-char-p statement :end (1+ last) :from-end t)))
                    (cons (subseq statement (1+ first) (1+ last))
                          (cond ((search "..." statement) :variadic)
                                ((search "va_list" statement) :va-list)
                                (t :fixed)))))))

(defvar *header-prototypes* nil
  "What HEADER-PROTOTYPES read, kept for the run: the header does not change.")

(defun header-prototypes ()
  "The prototypes the binding looks at, as (C-NAME . KIND), in header order."
  (or *header-prototypes*
      (setf *header-prototypes*
            (loop for header in *bound-headers*
                  append (declared-prototypes header)))))

(defun c-names-of-kind (&rest kinds)
  (loop for (name . kind) in (header-prototypes)
        when (member kind kinds) collect name))

(defun unbound-c-names ()
  "The prototypes the rule skips: variadic ones and those that take a va_list."
  (c-names-of-kind :variadic :va-list))

(defun fixed-c-names ()
  (c-names-of-kind :fixed))

(defun header-integer-macro (header name)
  "The value of '#define NAME <decimal>' in HEADER, or NIL."
  (let* ((text (header-text header))
         (define (search (format nil "#define ~A " name) text)))
    (and define
         (let ((start (position-if #'digit-char-p text :start (+ define 8 (length name)))))
           (parse-integer text :start start :junk-allowed t)))))

(defun header-version ()
  "IMPELLER_VERSION_MAJOR.IMPELLER_VERSION_MINOR.IMPELLER_VERSION_PATCH of the vendored header."
  (format nil "~D.~D.~D"
          (header-integer-macro "impeller.h" "IMPELLER_VERSION_MAJOR")
          (header-integer-macro "impeller.h" "IMPELLER_VERSION_MINOR")
          (header-integer-macro "impeller.h" "IMPELLER_VERSION_PATCH")))

(defun packed-version (variant major minor patch)
  "IMPELLER_MAKE_VERSION of the header, written out."
  (logior (ash variant 29) (ash major 22) (ash minor 12) patch))

(defun c-integer (text)
  "The value of TEXT, a decimal literal or 'A << B' of two of them."
  (let ((shift (search "<<" text)))
    (if shift
        (ash (parse-integer text :end shift) (parse-integer text :start (+ shift 2)))
        (parse-integer text))))

(defun header-enum-members ()
  "Every member of every enum of the vendored header as (C-NAME . VALUE), in
header order: a member counts on from the one before unless it is given."
  (let ((text (header-text "impeller.h")) (marker "typedef enum ")
        (blank '(#\Space #\Tab #\Newline)))
    (loop for start = (search marker text) then (search marker text :start2 close)
          while start
          for open = (position #\{ text :start start)
          for close = (position #\} text :start open)
          append (let ((next 0))
                   (loop for entry in (uiop:split-string (subseq text (1+ open) close)
                                                         :separator '(#\,))
                         for trimmed = (string-trim blank entry)
                         unless (string= trimmed "")
                           collect (let* ((equals (position #\= trimmed))
                                          (member (string-trim blank (subseq trimmed 0 equals)))
                                          (value (if equals
                                                     (c-integer (subseq trimmed (1+ equals)))
                                                     next)))
                                     (setf next (1+ value))
                                     (cons member value)))))))

(defun quoted (name)
  (format nil "\"~A\"" name))

;;; --- the name rule of the contract, written out a second time ---

(defun lisp-name (c-name)
  "C-NAME in upper case, _ as -, and a - before an upper-case letter that
follows a lower-case letter or a digit, and before the last letter of an
upper-case run that a lower-case letter follows."
  (with-output-to-string (out)
    (loop for index from 0 below (length c-name)
          for char = (char c-name index)
          for previous = (and (plusp index) (char c-name (1- index)))
          for next = (and (< (1+ index) (length c-name)) (char c-name (1+ index)))
          do (cond ((char= char #\_) (write-char #\- out))
                   (t (when (and previous
                                 (upper-case-p char)
                                 (or (lower-case-p previous)
                                     (digit-char-p previous)
                                     (and (upper-case-p previous) next (lower-case-p next))))
                        (write-char #\- out))
                      (write-char (char-upcase char) out))))))

(defun constant-symbol-name (c-name)
  "The name of the constant of an enum member or an integer macro: the name
rule between +, an enum member without its leading k."
  (format nil "+~A+"
          (lisp-name (if (and (> (length c-name) 1)
                              (char= #\k (char c-name 0))
                              (upper-case-p (char c-name 1)))
                         (subseq c-name 1)
                         c-name))))

;;; --- the generated package, by name ---

(defun bound-c-names ()
  (mapcar #'car (ffi:impeller-bindings)))

(defun ffi-symbol (name)
  "The external symbol NAME of CL-STACK-IMPELLER.FFI, or NIL."
  (multiple-value-bind (symbol status) (find-symbol name '#:cl-stack-impeller.ffi)
    (and (eq status :external) symbol)))

(defun ffi-constants ()
  "The exported constants of CL-STACK-IMPELLER.FFI."
  (let ((constants '()))
    (do-external-symbols (symbol '#:cl-stack-impeller.ffi)
      (when (and (boundp symbol) (constantp symbol))
        (push symbol constants)))
    constants))

(defun source-files ()
  (directory (merge-pathnames "**/*.lisp" (system-file "src/"))))

;;; --- files and directories ---

(defun fresh-directory (prefix)
  (let ((directory (merge-pathnames
                    (format nil "~A-~36R/" prefix (random (expt 36 8) (make-random-state t)))
                    (uiop:temporary-directory))))
    (ensure-directories-exist directory)
    (truename directory)))

(defun call-with-empty-directory (function)
  "Call FUNCTION with the truename of a new empty directory, removed afterwards."
  (let ((directory (fresh-directory "cl-stack-impeller-empty")))
    (unwind-protect (funcall function directory)
      (uiop:delete-empty-directory directory))))

(defun call-with-include-directory (headers function)
  "Call FUNCTION with a new include directory. HEADERS is a list of
(FILE-NAME LINE...): each becomes FILE-NAME in it."
  (let ((directory (fresh-directory "cl-stack-impeller-include")))
    (unwind-protect
         (progn
           (loop for (name . lines) in headers
                 do (with-open-file (out (merge-pathnames name directory)
                                         :direction :output :external-format :utf-8)
                      (dolist (line lines)
                        (write-string line out)
                        (write-char #\Newline out))))
           (funcall function directory))
      (uiop:delete-directory-tree directory :validate (constantly t) :if-does-not-exist :ignore))))

(defun generated-text (directory header)
  "What the generator writes for HEADER of the include directory DIRECTORY."
  (with-output-to-string (out)
    (gen:generate-bindings :stream out :include-directory directory :headers (list header))))

(defun overlay-directories ()
  "Where the contract lets the library come from: $CL_STACK_IMPELLER_NATIVE, native/, lib/<platform>/."
  (remove nil
          (list (let ((override (uiop:getenvp "CL_STACK_IMPELLER_NATIVE")))
                  (and override (probe-file (uiop:ensure-directory-pathname override))))
                (probe-file (system-file "native/"))
                (probe-file (system-file (format nil "lib/~A/" (impeller:impeller-platform)))))))

;;; --- structs ---

(defun slot (pointer type name)
  (cffi:foreign-slot-value pointer type name))

(defun set-slots (pointer type &rest names-and-values)
  "Store each value in the slot of that name of the foreign TYPE at POINTER."
  (loop for (name value) on names-and-values by #'cddr
        do (setf (cffi:foreign-slot-value pointer type name) value))
  pointer)

(defun set-color (pointer red green blue &optional (alpha 1.0))
  (set-slots pointer '(:struct ffi:impeller-color)
             :red red :green green :blue blue :alpha alpha
             :color-space ffi:+impeller-color-space-srgb+))

(defun set-rect (pointer x y width height)
  (set-slots pointer '(:struct ffi:impeller-rect) :x x :y y :width width :height height))

(defun rect-list (pointer)
  (loop for name in '(:x :y :width :height)
        collect (slot pointer '(:struct ffi:impeller-rect) name)))

;;; --- text ---

(defun make-paragraph (width &key (text *text*) (font-size 24.0))
  "A paragraph of TEXT, black, laid out at WIDTH. The caller releases it. No
window and no graphics context are needed. Everything else made on the way is
released here."
  (impeller:with-impeller-handles
      ((typography :typography-context (ffi:impeller-typography-context-new))
       (style :paragraph-style (ffi:impeller-paragraph-style-new))
       (paint :paint (ffi:impeller-paint-new))
       (builder :paragraph-builder (ffi:impeller-paragraph-builder-new typography)))
    (cffi:with-foreign-object (color '(:struct ffi:impeller-color))
      (ffi:impeller-paint-set-color paint (set-color color 0.0 0.0 0.0)))
    (ffi:impeller-paragraph-style-set-foreground style paint)
    (ffi:impeller-paragraph-style-set-font-size style font-size)
    (ffi:impeller-paragraph-builder-push-style builder style)
    (cffi:with-foreign-string ((octets size) text :encoding :utf-8 :null-terminated-p nil)
      (ffi:impeller-paragraph-builder-add-text builder octets size))
    (let ((paragraph (ffi:impeller-paragraph-builder-build-paragraph-new builder width)))
      (when (cffi:null-pointer-p paragraph)
        (error "ImpellerParagraphBuilderBuildParagraphNew gave NULL."))
      paragraph)))

(defun glyph-plist (glyph)
  "What Impeller says of the glyph info GLYPH: the code unit range of its
cluster, the four members of its bounds as the library filled them, its
direction."
  (cffi:with-foreign-object (box '(:struct ffi:impeller-rect))
    (set-rect box -1.0 -1.0 -1.0 -1.0)
    (ffi:impeller-glyph-info-get-grapheme-cluster-bounds glyph box)
    (list :begin (ffi:impeller-glyph-info-get-grapheme-cluster-code-unit-range-begin glyph)
          :end (ffi:impeller-glyph-info-get-grapheme-cluster-code-unit-range-end glyph)
          :bounds (rect-list box)
          :direction (ffi:impeller-glyph-info-get-text-direction glyph)
          :ellipsis (ffi:impeller-glyph-info-is-ellipsis glyph))))

(defun glyph-at-index (paragraph index)
  "GLYPH-PLIST of the glyph at the UTF-16 code unit INDEX of PARAGRAPH."
  (impeller:with-impeller-handles
      ((glyph :glyph-info
              (ffi:impeller-paragraph-create-glyph-info-at-code-unit-index-new paragraph index)))
    (glyph-plist glyph)))

(defun glyph-at-point (paragraph x y)
  "GLYPH-PLIST of the glyph closest to the point X, Y of PARAGRAPH."
  (impeller:with-impeller-handles
      ((glyph :glyph-info
              (ffi:impeller-paragraph-create-glyph-info-at-paragraph-coordinates-new
               paragraph (coerce x 'double-float) (coerce y 'double-float))))
    (glyph-plist glyph)))

(defun glyph-centre (glyph)
  "The centre of the cluster of a GLYPH-PLIST, as two values: across, down.
Impeller 1.4.0 fills the bounds with the two origins exchanged: the member x
holds the distance down and the member y the distance across (task.md, 'What
Impeller 1.4.0 does'). The centre is taken accordingly."
  (destructuring-bind (down across width height) (getf glyph :bounds)
    (values (+ across (/ width 2)) (+ down (/ height 2)))))

;;; --- seeing an object die ---
;;;
;;; Impeller has no way to ask for a reference count. A font registered with a
;;; typography context is held by that context alone, and the release callback
;;; of the font's mapping runs when the context is destroyed, on the thread
;;; that released it: the tests see the destruction of a typography context by
;;; that callback.

(defvar *released* '()
  "The tags of the font mappings Impeller released, newest first. Set with
SETF and never bound: the callback is free to run on any thread.")

(cffi:defcallback note-release :void ((tag :pointer))
  (push (cffi:pointer-address tag) *released*))

(defun font-candidates ()
  "Font files one of which every supported platform has."
  (let ((windows (uiop:ensure-directory-pathname (or (uiop:getenvp "WINDIR") "C:/Windows"))))
    (list (merge-pathnames "Fonts/arial.ttf" windows)
          (merge-pathnames "Fonts/segoeui.ttf" windows)
          (merge-pathnames "Fonts/tahoma.ttf" windows))))

(defvar *font-data* nil
  "(POINTER . LENGTH): a font file in foreign memory, kept for the life of the
image, since Impeller may read it until it calls the release callback.")

(defun font-data ()
  (or *font-data*
      (let ((file (find-if #'probe-file (font-candidates))))
        (unless file
          (error "No font file to register: none of ~{~A~^, ~} exists." (font-candidates)))
        (with-open-file (in file :element-type '(unsigned-byte 8))
          (let ((octets (make-array (file-length in) :element-type '(unsigned-byte 8))))
            (read-sequence octets in)
            (setf *font-data*
                  (cons (cffi:foreign-alloc :uint8 :initial-contents octets)
                        (length octets))))))))

(defun register-probe-font (typography tag)
  "Register a font with the typography context TYPOGRAPHY, under a mapping
whose release callback pushes the integer TAG on *RELEASED*."
  (destructuring-bind (data . length) (font-data)
    (cffi:with-foreign-object (mapping '(:struct ffi:impeller-mapping))
      (set-slots mapping '(:struct ffi:impeller-mapping)
                 :data data :length length :on-release (cffi:callback note-release))
      (unless (ffi:impeller-typography-context-register-font
               typography mapping (cffi:make-pointer tag) "cl-stack-impeller-probe")
        (error "ImpellerTypographyContextRegisterFont refused the font."))
      t)))

;;; --- a window, an OpenGL ES context, and GL calls of the tests' own ---

(defconstant +gl-no-error+ 0)
(defconstant +gl-scissor-test+ #x0C11)
(defconstant +gl-texture+ #x1702)
(defconstant +gl-version+ #x1F02)
(defconstant +gl-color-buffer-bit+ #x4000)
(defconstant +gl-framebuffer-attachment-red-size+ #x8212)
(defconstant +gl-framebuffer-attachment-alpha-size+ #x8215)
(defconstant +gl-framebuffer-attachment-depth-size+ #x8216)
(defconstant +gl-framebuffer-attachment-stencil-size+ #x8217)
(defconstant +gl-framebuffer-binding+ #x8CA6)
(defconstant +gl-framebuffer-attachment-object-type+ #x8CD0)
(defconstant +gl-framebuffer-attachment-object-name+ #x8CD1)
(defconstant +gl-framebuffer-complete+ #x8CD5)
(defconstant +gl-color-attachment0+ #x8CE0)
(defconstant +gl-depth-attachment+ #x8D00)
(defconstant +gl-stencil-attachment+ #x8D20)
(defconstant +gl-framebuffer+ #x8D40)
(defconstant +gl-renderbuffer+ #x8D41)

(defun resolve (name)
  "The resolver the tests give to cl-stack-impeller: the GL function NAME of
the current context, through SDL."
  (sdl:sdl-gl-get-proc-address name))

(defun gl-address (name)
  (let ((address (sdl:sdl-gl-get-proc-address name)))
    (when (cffi:null-pointer-p address)
      (error "The current GL context has no ~A." name))
    address))

(defmacro gl (name &rest types-and-values)
  "Call the GL function NAME of the current context, as CFFI:FOREIGN-FUNCALL."
  `(cffi:foreign-funcall-pointer (gl-address ,name) () ,@types-and-values))

(defun gl-error ()
  (gl "glGetError" :unsigned-int))

(defun gl-string (name)
  (gl "glGetString" :unsigned-int name :string))

(defun gl-integer (name)
  (cffi:with-foreign-object (value :int)
    (setf (cffi:mem-ref value :int) -1)
    (gl "glGetIntegerv" :unsigned-int name :pointer value :void)
    (cffi:mem-ref value :int)))

(defun gl-attachment (attachment parameter)
  "glGetFramebufferAttachmentParameteriv of the bound framebuffer."
  (cffi:with-foreign-object (value :int)
    (setf (cffi:mem-ref value :int) -1)
    (gl "glGetFramebufferAttachmentParameteriv"
        :unsigned-int +gl-framebuffer+ :unsigned-int attachment :unsigned-int parameter
        :pointer value :void)
    (cffi:mem-ref value :int)))

(defun gl-clear (red green blue alpha &optional box)
  "Clear the bound framebuffer to a colour; with BOX (x y width height in GL's
window coordinates, whose origin is the bottom left corner), only that box."
  (when box
    (gl "glEnable" :unsigned-int +gl-scissor-test+ :void)
    (destructuring-bind (x y width height) box
      (gl "glScissor" :int x :int y :int width :int height :void)))
  (gl "glClearColor" :float red :float green :float blue :float alpha :void)
  (gl "glClear" :unsigned-int +gl-color-buffer-bit+ :void)
  (when box
    (gl "glDisable" :unsigned-int +gl-scissor-test+ :void)))

(defun call-with-gl-window (width height function)
  "Call FUNCTION with a hidden SDL window of WIDTH by HEIGHT whose OpenGL ES
3.0 context is current, on this thread, float traps masked. SDL is opened
before and closed after; the context and the window are destroyed on every way
out, after FUNCTION has returned. A window or a context that cannot be made is
an error and the test fails: never a skip, and no other profile is tried."
  (impeller:call-with-impeller-float-traps
   (lambda ()
     (sdl3:call-with-sdl3-float-traps
      (lambda ()
        (sdl3:open-sdl3 :subsystems '(:video :events))
        (unwind-protect
             (progn
               (sdl:sdl-gl-reset-attributes)
               (unless (and (sdl:sdl-gl-set-attribute sdl:+sdl-gl-context-profile-mask+
                                                      sdl:+sdl-gl-context-profile-es+)
                            (sdl:sdl-gl-set-attribute sdl:+sdl-gl-context-major-version+ 3)
                            (sdl:sdl-gl-set-attribute sdl:+sdl-gl-context-minor-version+ 0)
                            (sdl:sdl-gl-set-attribute sdl:+sdl-gl-stencil-size+ 8))
                 (error "SDL_GL_SetAttribute: ~A" (sdl:sdl-get-error)))
               (let ((window (sdl:sdl-create-window
                              "cl-stack-impeller test" width height
                              (logior sdl:+sdl-window-hidden+ sdl:+sdl-window-opengl+))))
                 (when (cffi:null-pointer-p window)
                   (error "SDL_CreateWindow: ~A" (sdl:sdl-get-error)))
                 (unwind-protect
                      (let ((context (sdl:sdl-gl-create-context window)))
                        (when (cffi:null-pointer-p context)
                          (error "SDL_GL_CreateContext (OpenGL ES 3.0): ~A" (sdl:sdl-get-error)))
                        (unwind-protect
                             (progn
                               (unless (sdl:sdl-gl-make-current window context)
                                 (error "SDL_GL_MakeCurrent: ~A" (sdl:sdl-get-error)))
                               (funcall function window))
                          (sdl:sdl-gl-destroy-context context)))
                   (sdl:sdl-destroy-window window))))
          (sdl3:close-sdl3)))))))

;;; --- pixels read back: (aref pixels row column channel), row 0 at the top ---

(defun pixel (pixels row column)
  (loop for channel below 4 collect (aref pixels row column channel)))

(defun red-p (pixels row column)
  "The red of the frame test, 0.85 0.1 0.1, and nothing white or dark."
  (and (> (aref pixels row column 0) 180)
       (< (aref pixels row column 1) 80)
       (< (aref pixels row column 2) 80)))

(defun white-p (pixels row column)
  (equal '(255 255 255 255) (pixel pixels row column)))

(defun dark-p (pixels row column)
  (and (< (aref pixels row column 0) 100)
       (< (aref pixels row column 1) 100)
       (< (aref pixels row column 2) 100)))

(defun count-pixels (predicate pixels &key (rows (list 0 (array-dimension pixels 0)))
                                        (columns (list 0 (array-dimension pixels 1)))
                                        outside)
  "How many pixels satisfy PREDICATE in the box of ROWS and COLUMNS (each a
list of a first index and the index after the last); with OUTSIDE, how many
outside that box."
  (let ((count 0))
    (dotimes (row (array-dimension pixels 0) count)
      (dotimes (column (array-dimension pixels 1))
        (let ((inside (and (<= (first rows) row) (< row (second rows))
                           (<= (first columns) column) (< column (second columns)))))
          (when (and (if outside (not inside) inside)
                     (funcall predicate pixels row column))
            (incf count)))))))

(defun milliseconds-since (start)
  (round (* 1000 (- (get-internal-real-time) start)) internal-time-units-per-second))
