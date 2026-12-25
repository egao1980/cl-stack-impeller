(in-package #:cl-stack-impeller.generator)

;;; Reading a header into declarations. Continued lines are joined first, then
;;; comments go, as in C, then the lines of the preprocessor: integer macros are
;;; kept, everything else on such a line is dropped, so both branches of an #if are
;;; read and #include is not followed. The rest is cut into statements at each ;
;;; outside braces. A statement that is not one of the forms known here is an error:
;;; nothing is skipped silently but prototypes with ... or a va_list.
;;;
;;; Types are only spelled out here (C-TYPE). What they mean is resolve.lisp's.

(defstruct (c-type (:constructor make-c-type (base stars const-p)))
  "A C type as the header spells it: its name, the number of stars, and whether
what it names (or the first star points to) is const."
  base stars const-p)

(defstruct declarator
  "A parameter or a struct member: its C name (NIL for an unnamed parameter), its
type, and the length of an array or NIL. A result is one without a name."
  name type count)

(defstruct prototype name result parameters)

(defstruct struct name members)

(defstruct header
  "The declarations of the headers read, each list in header order. MACROS and
MEMBERS are alists of C name and integer. HANDLES, CALLBACKS and ENUMS are type
names. SKIPPED counts the prototypes with ... or a va_list."
  macros members handles callbacks enums structs prototypes (skipped 0))

;;; --- text to tokens ---

(defun word-char-p (char)
  (or (alphanumericp char) (char= char #\_)))

(defun word-p (token)
  (and token (word-char-p (char token 0)) (not (digit-char-p (char token 0)))))

(defun literal-end (text start)
  "The index after the string or character literal of TEXT that opens at START.
An unterminated literal ends at its line's end."
  (let ((quote (char text start)))
    (loop with index = (1+ start)
          while (< index (length text))
          do (let ((char (char text index)))
               (cond ((char= char #\\) (incf index 2))
                     ((char= char quote) (return (1+ index)))
                     ((char= char #\Newline) (return index))
                     (t (incf index))))
          finally (return (length text)))))

(defun strip-comments (text)
  "TEXT without C comments. Literals are copied as they are, and a block comment
leaves a space and its newlines."
  (with-output-to-string (out)
    (let ((index 0) (end (length text)))
      (flet ((next-is (char)
               (and (< (1+ index) end) (char= char (char text (1+ index))))))
        (loop while (< index end)
              do (let ((char (char text index)))
                   (cond ((and (char= char #\/) (next-is #\*))
                          (let ((close (or (search "*/" text :start2 (+ index 2)) end)))
                            (write-char #\Space out)
                            (loop for position from index below close
                                  when (char= #\Newline (char text position))
                                    do (write-char #\Newline out))
                            (setf index (min end (+ close 2)))))
                         ((and (char= char #\/) (next-is #\/))
                          (setf index (or (position #\Newline text :start index) end)))
                         ((or (char= char #\") (char= char #\'))
                          (let ((close (min end (literal-end text index))))
                            (write-string text out :start index :end close)
                            (setf index close)))
                         (t (write-char char out) (incf index)))))))))

(defun join-continued-lines (text)
  "TEXT without carriage returns and without each backslash at a line's end and that
line end. As in C, this comes before comments are looked for: the line after a //
comment that ends in a backslash is comment too."
  (let ((text (remove #\Return text)))
    (with-output-to-string (out)
      (loop with start = 0
            for backslash = (search '(#\\ #\Newline) text :start2 start)
            do (write-string text out :start start :end backslash)
            while backslash
            do (setf start (+ backslash 2))))))

(defun tokenize (text)
  "The C tokens of TEXT as strings: words and numbers, literals, the ellipsis,
<<, and every other character alone."
  (let ((tokens '()) (index 0) (end (length text)))
    (flet ((take (stop)
             (push (subseq text index stop) tokens)
             (setf index stop))
           (at-p (string)
             (let ((stop (+ index (length string))))
               (and (<= stop end) (string= string text :start2 index :end2 stop)))))
      (loop while (< index end)
            do (let ((char (char text index)))
                 (cond ((member char '(#\Space #\Tab #\Newline #\Page #\Return)) (incf index))
                       ((word-char-p char)
                        (take (or (position-if-not #'word-char-p text :start index) end)))
                       ((or (char= char #\") (char= char #\'))
                        (take (min end (literal-end text index))))
                       ((at-p "...") (take (+ index 3)))
                       ((at-p "<<") (take (+ index 2)))
                       (t (take (1+ index)))))))
    (nreverse tokens)))

(defun has-token-p (string tokens)
  (member string tokens :test #'equal))

(defun split-tokens (tokens separator)
  "TOKENS cut at each SEPARATOR that is not inside parentheses or braces. An
empty part after the last separator is no part."
  (let ((parts '()) (part '()) (depth 0))
    (dolist (token tokens)
      (cond ((and (zerop depth) (string= token separator))
             (push (nreverse part) parts)
             (setf part '()))
            (t (cond ((has-token-p token '("(" "{")) (incf depth))
                     ((has-token-p token '(")" "}")) (decf depth)))
               (push token part))))
    (when part
      (push (nreverse part) parts))
    (nreverse parts)))

(defun tokens-text (tokens)
  (format nil "~{~A~^ ~}" tokens))

(defun refuse (tokens control &rest arguments)
  "The header holds something the generator does not know. Nothing is guessed."
  (error "~?~%in: ~A" control arguments (tokens-text tokens)))

;;; --- integers ---

(defun integer-literal (token)
  "The value of the C integer literal TOKEN (decimal, 0x hex, leading-0 octal,
u and l suffixes), or NIL when TOKEN is not one."
  (let* ((digits (string-right-trim "uUlL" token))
         (hex-p (and (> (length digits) 2) (string-equal "0x" digits :end2 2)))
         (radix (cond (hex-p 16)
                      ((and (> (length digits) 1) (char= #\0 (char digits 0))) 8)
                      (t 10)))
         (start (if hex-p 2 0)))
    (and (< start (length digits))
         (loop for index from start below (length digits)
               always (digit-char-p (char digits index) radix))
         (parse-integer digits :start start :radix radix))))

(defun member-value (tokens)
  "The value of an enum member: TOKENS are an integer literal or A << B."
  (let ((value (cond ((= 1 (length tokens))
                      (integer-literal (first tokens)))
                     ((and (= 3 (length tokens)) (string= "<<" (second tokens)))
                      (let ((number (integer-literal (first tokens)))
                            (shift (integer-literal (third tokens))))
                        (and number shift (< shift 32) (ash number shift)))))))
    (unless (typep value '(signed-byte 32))
      (refuse tokens "This is no int written as an integer or A << B"))
    value))

;;; --- directives ---

(defun read-directive (line header)
  "Record the macro of LINE, a line that starts with #, when it is an object-like
#define whose body is one integer literal. Any other directive is dropped."
  (let* ((start (position-if #'word-char-p line))
         (tokens (and start (tokenize (subseq line start))))
         (name (second tokens)))
    (when (and (equal "define" (first tokens)) (= 3 (length tokens)))
      (let ((value (integer-literal (third tokens)))
            (known (assoc name (header-macros header) :test #'string=)))
        (cond ((null value))
              ((null known) (push (cons name value) (header-macros header)))
              ((/= value (cdr known))
               (refuse tokens "~A is defined as ~D too" name (cdr known))))))))

(defun read-directives (text header)
  "TEXT without the lines that start with #, which are recorded in HEADER."
  (with-output-to-string (out)
    (with-input-from-string (in text)
      (loop for line = (read-line in nil)
            while line
            do (if (uiop:string-prefix-p "#" (string-left-trim '(#\Space #\Tab) line))
                   (read-directive line header)
                   (write-line line out))))))

;;; --- statements ---

(defun annotation-p (token)
  "True for an all-capital IMPELLER_ word: a macro, never part of a type."
  (and (> (length token) 9)
       (string= "IMPELLER_" token :end2 9)
       (notany #'lower-case-p token)))

(defun read-declarator (tokens)
  "The DECLARATOR that TOKENS, a parameter, a struct member or a result, spell."
  (let* ((all tokens)
         (tokens (remove-if #'annotation-p tokens))
         (bracket (has-token-p "[" tokens))
         (count (when bracket
                  (or (and (= 3 (length bracket))
                           (string= "]" (third bracket))
                           (integer-literal (second bracket)))
                      (refuse all "The generator does not know this array"))))
         (words (remove "const" (ldiff tokens bracket) :test #'string=))
         (name (when (> (count-if #'word-p words) 1)
                 (first (last words))))
         (spelled (if name (butlast words) words))
         (base (first spelled))
         (stars (rest spelled)))
    (unless (and (word-p base)
                 (or (null name) (word-p name))
                 (every (lambda (token) (string= "*" token)) stars))
      (refuse all "The generator does not know this type"))
    (make-declarator
     :name name
     :count count
     :type (make-c-type base (length stars)
                        (and (has-token-p "const" (ldiff tokens (has-token-p "*" tokens))) t)))))

(defun read-prototype (tokens header)
  "Record the prototype TOKENS, what follows IMPELLER_EXPORT. One with ... or a
va_list among its parameters is counted and dropped before a type is read."
  (let* ((all tokens)
         (tokens (remove-if #'annotation-p tokens))
         (open (has-token-p "(" tokens))
         (before (ldiff tokens open))
         (inside (butlast (rest open)))
         (name (first (last before))))
    (unless (and open (word-p name) (rest before) (equal ")" (first (last open))))
      (refuse all "The generator does not know this prototype"))
    (if (or (has-token-p "..." inside) (has-token-p "va_list" inside))
        (incf (header-skipped header))
        (let ((result (read-declarator (butlast before)))
              (parameters (if (equal '("void") inside)
                              '()
                              (mapcar #'read-declarator (split-tokens inside ",")))))
          (when (or (declarator-name result) (some #'declarator-count (cons result parameters)))
            (refuse all "The generator does not know this prototype"))
          (push (make-prototype :name name :result (declarator-type result) :parameters parameters)
                (header-prototypes header))))))

(defun read-enum (inside header)
  "Record the members of an enum, the tokens INSIDE its braces."
  (let ((next 0))
    (dolist (member (split-tokens inside ","))
      (let ((value (cond ((null (rest member)) next)
                         ((string= "=" (second member)) (member-value (cddr member)))
                         (t (refuse member "The generator does not know this enum member")))))
        (push (cons (first member) value) (header-members header))
        (setf next (1+ value))))))

(defun read-struct (name inside header)
  "Record the struct NAME, whose members are the tokens INSIDE its braces."
  (let ((members (mapcar #'read-declarator (split-tokens inside ";"))))
    (unless (and members (every #'declarator-name members))
      (refuse inside "The generator does not know the members of ~A" name))
    (push (make-struct :name name :members members) (header-structs header))))

(defun read-typedef (tokens header)
  "Record the type TOKENS, what follows typedef, define: an enum or a struct with
its members, or a pointer to a function."
  (let* ((open (has-token-p "{" tokens))
         (head (ldiff tokens open))
         (tail (has-token-p "}" open))
         (name (second tail)))
    (cond ((and open (<= (length head) 2) (= 2 (length tail)) (word-p name)
                (has-token-p (first head) '("enum" "struct")))
           (let ((inside (ldiff (rest open) tail)))
             (cond ((string= "enum" (first head))
                    (push name (header-enums header))
                    (read-enum inside header))
                   (t (read-struct name inside header)))))
          ((destructuring-bind (&optional open star name close next &rest more)
               (has-token-p "(" tokens)
             (declare (ignore more))
             (when (and open (equal "*" star) (word-p name) (equal ")" close) (equal "(" next))
               (push name (header-callbacks header)))))
          (t (refuse tokens "The generator does not know this typedef")))))

(defun read-statement (tokens header)
  "Record what the statement TOKENS declares. It is known by its first word that is
no annotation: a macro without a ; of its own (IMPELLER_EXTERN_C_BEGIN) stands
before the statement that follows it."
  (loop for rest on tokens
        for token = (first rest)
        do (cond ((string= "IMPELLER_DEFINE_HANDLE" token)
                  (destructuring-bind (&optional open name close &rest more) (rest rest)
                    (unless (and (equal "(" open) (word-p name) (equal ")" close) (null more))
                      (refuse tokens "The generator does not know this handle"))
                    (push name (header-handles header)))
                  (return))
                 ((string= "IMPELLER_EXPORT" token)
                  (read-prototype (rest rest) header)
                  (return))
                 ((string= "typedef" token)
                  (read-typedef (remove-if #'annotation-p (rest rest)) header)
                  (return))
                 ((not (annotation-p token))
                  (refuse tokens "The generator does not know this declaration")))))

(defun read-headers (directory names)
  "The HEADER with the declarations of the header files NAMES of DIRECTORY."
  (let ((header (make-header)))
    (dolist (name names)
      (let ((text (uiop:read-file-string (merge-pathnames name directory)
                                         :external-format :latin-1)))
        (dolist (statement (split-tokens
                            (tokenize (read-directives (strip-comments (join-continued-lines text))
                                                       header))
                            ";"))
          (read-statement statement header))))
    (setf (header-macros header) (nreverse (header-macros header))
          (header-members header) (nreverse (header-members header))
          (header-handles header) (nreverse (header-handles header))
          (header-callbacks header) (nreverse (header-callbacks header))
          (header-enums header) (nreverse (header-enums header))
          (header-structs header) (nreverse (header-structs header))
          (header-prototypes header) (nreverse (header-prototypes header)))
    header))
