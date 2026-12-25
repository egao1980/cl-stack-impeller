(in-package #:cl-stack-impeller.generator)

;;; From C declarations to Lisp names and CFFI types. Every refusal that needs the
;;; whole header is made here, before a character is written.

(defstruct model
  "What src/bindings.lisp says, as text ready to print, in header order.
CONSTANTS: (name . integer). STRUCTS: (name (slot type count)...).
FUNCTIONS: (c-name name result-type prototype-text (parameter type)...)."
  version constants structs functions skipped)

;;; --- names ---

(defun lisp-name (c-name)
  "C-NAME in lower case, _ as -, and a - before an upper-case letter that
follows a lower-case letter or a digit, and before the last letter of an
upper-case run that a lower-case letter follows."
  (let ((name (with-output-to-string (out)
                (loop for index from 0 below (length c-name)
                      for char = (char c-name index)
                      for previous = (and (plusp index) (char c-name (1- index)))
                      for next = (and (< (1+ index) (length c-name)) (char c-name (1+ index)))
                      do (cond ((char= char #\_) (write-char #\- out))
                               (t (when (and previous
                                             (upper-case-p char)
                                             (or (lower-case-p previous)
                                                 (digit-char-p previous)
                                                 (and (upper-case-p previous)
                                                      next
                                                      (lower-case-p next))))
                                    (write-char #\- out))
                                  (write-char (char-downcase char) out)))))))
    (unless (and (plusp (length name))
                 (every (lambda (char)
                          (or (char<= #\a char #\z) (char<= #\0 char #\9) (char= char #\-)))
                        name))
      (error "~S does not give a Lisp name: ~S." c-name name))
    name))

(defun constant-name (c-name)
  "The name of a constant: C-NAME by the rule of LISP-NAME, without the k an enum
member starts with, between plus signs."
  (format nil "+~A+"
          (lisp-name (if (and (> (length c-name) 1)
                              (char= #\k (char c-name 0))
                              (upper-case-p (char c-name 1)))
                         (subseq c-name 1)
                         c-name))))

(defun check-distinct (names what)
  "Return NAMES. One that is there twice is an error."
  (let ((seen (make-hash-table :test #'equal)))
    (dolist (name names names)
      (when (gethash name seen)
        (error "Two ~A have the name ~A." what name))
      (setf (gethash name seen) t))))

;;; --- types ---

(defparameter *value-types*
  '(("bool" . "(:boolean :uint8)")
    ("int" . ":int") ("float" . ":float") ("double" . ":double") ("size_t" . ":size")
    ("uint8_t" . ":uint8") ("uint16_t" . ":uint16") ("uint32_t" . ":uint32") ("uint64_t" . ":uint64")
    ("int8_t" . ":int8") ("int16_t" . ":int16") ("int32_t" . ":int32") ("int64_t" . ":int64"))
  "The C types the generator knows by itself, with the CFFI type of each.")

(defun make-type-table (header)
  "Each type a declaration of HEADER may use. The value is the CFFI type of a value
of the type, :STRUCT, or :NO-VALUE when only a pointer to it can be passed."
  (let ((table (make-hash-table :test #'equal)))
    (flet ((note (name meaning)
             (when (gethash name table)
               (error "The type ~A is defined twice." name))
             (setf (gethash name table) meaning)))
      (loop for (name . type) in *value-types* do (note name type))
      (note "void" :no-value)
      (note "char" :no-value)
      (dolist (name (header-handles header)) (note name ":pointer"))
      (dolist (name (header-callbacks header)) (note name ":pointer"))
      (dolist (name (header-enums header)) (note name ":int"))
      (dolist (struct (header-structs header)) (note (struct-name struct) :struct)))
    table))

(defun c-type-text (type)
  (format nil "~:[~;const ~]~A~@[ ~A~]"
          (c-type-const-p type)
          (c-type-base type)
          (and (plusp (c-type-stars type))
               (make-string (c-type-stars type) :initial-element #\*))))

(defun ffi-type (type role table where)
  "The CFFI type, as text, of the C-TYPE TYPE. ROLE is :PARAMETER, :RESULT or
:MEMBER. WHERE names the declaration in an error."
  (let* ((base (c-type-base type))
         (stars (c-type-stars type))
         (meaning (or (gethash base table)
                      (error "The header does not define the type ~A, in ~A." base where))))
    (cond ((and (string= "char" base) (= 1 stars) (c-type-const-p type) (not (eq role :member)))
           ":string")
          ((plusp stars) ":pointer")
          ((stringp meaning) meaning)
          ((and (eq meaning :struct) (eq role :member))
           (format nil "(:struct ~A)" (lisp-name base)))
          ((and (string= "void" base) (eq role :result)) ":void")
          (t (error "~A by value is not supported, in ~A." base where)))))

;;; --- declarations ---

(defun version-numbers (header)
  "The variant, major, minor and patch numbers of the header."
  (loop for name in '("IMPELLER_VERSION_VARIANT" "IMPELLER_VERSION_MAJOR"
                      "IMPELLER_VERSION_MINOR" "IMPELLER_VERSION_PATCH")
        collect (or (cdr (assoc name (header-macros header) :test #'string=))
                    (error "The bound headers do not define ~A." name))))

(defun pack-version (variant major minor patch)
  "IMPELLER_MAKE_VERSION of the header."
  (logior (ash variant 29) (ash major 22) (ash minor 12) patch))

(defun resolve-constants (header)
  (let ((constants (append (header-macros header)
                           (list (cons "IMPELLER_VERSION"
                                       (apply #'pack-version (version-numbers header))))
                           (header-members header))))
    (mapcar #'cons
            (check-distinct (loop for (name) in constants collect (constant-name name)) "constants")
            (mapcar #'cdr constants))))

(defun resolve-struct (struct table written)
  "WRITTEN are the names of the structs before this one: a member that is a struct
has to be one of them."
  (let* ((name (struct-name struct))
         (members (struct-members struct))
         (slots (check-distinct (loop for member in members
                                      collect (lisp-name (declarator-name member)))
                                (format nil "members of ~A" name))))
    (cons (lisp-name name)
          (loop for member in members
                for slot in slots
                for type = (declarator-type member)
                for where = (format nil "member ~A of ~A" (declarator-name member) name)
                do (when (and (zerop (c-type-stars type))
                              (eq :struct (gethash (c-type-base type) table))
                              (not (has-token-p (c-type-base type) written)))
                     (error "~A is defined after its use in ~A." (c-type-base type) where))
                collect (list slot (ffi-type type :member table where) (declarator-count member))))))

(defun prototype-text (prototype)
  "The prototype in one normal form, for the docstring."
  (format nil "~A ~A(~:[void~;~:*~{~A~^, ~}~])"
          (c-type-text (prototype-result prototype))
          (prototype-name prototype)
          (loop for parameter in (prototype-parameters prototype)
                collect (format nil "~A~@[ ~A~]"
                                (c-type-text (declarator-type parameter))
                                (declarator-name parameter)))))

(defun resolve-function (prototype table)
  (let* ((text (prototype-text prototype))
         (parameters (prototype-parameters prototype))
         (names (check-distinct (loop for parameter in parameters
                                      for position from 1
                                      collect (if (declarator-name parameter)
                                                  (lisp-name (declarator-name parameter))
                                                  (format nil "arg~D" position)))
                                (format nil "parameters of ~A" (prototype-name prototype)))))
    (list* (prototype-name prototype)
           (lisp-name (prototype-name prototype))
           (ffi-type (prototype-result prototype) :result table text)
           text
           (loop for parameter in parameters
                 for name in names
                 collect (list name (ffi-type (declarator-type parameter) :parameter table text))))))

(defparameter *own-functions* '("impeller-bindings" "impeller-header-version")
  "The functions of the generated package that are not bindings.")

(defun resolve-header (header)
  "The MODEL of HEADER."
  (let* ((table (make-type-table header))
         (structs (header-structs header))
         (model (make-model
                 :version (format nil "~{~D~^.~}" (rest (version-numbers header)))
                 :constants (resolve-constants header)
                 :structs (loop for struct in structs
                                collect (resolve-struct struct table written)
                                collect (struct-name struct) into written)
                 :functions (loop for prototype in (header-prototypes header)
                                  collect (resolve-function prototype table))
                 :skipped (header-skipped header))))
    (check-distinct (mapcar #'first (model-structs model)) "structs")
    (check-distinct (append *own-functions* (mapcar #'second (model-functions model))) "functions")
    model))
