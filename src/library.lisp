(in-package #:cl-stack-impeller)

;;; The native library. The ASDF component (:native-library "impeller" ...) of the
;;; system loads it from $CL_STACK_IMPELLER_NATIVE, native/ or lib/<pair>/. That
;;; component is optional, so a missing file is only a warning there. The last
;;; form of this file turns it into IMPELLER-LIBRARY-NOT-FOUND with the same
;;; search LOAD-IMPELLER-LIBRARY runs. The library is always opened by an absolute
;;; path, never through the system search path.

(defvar *loaded-library* nil
  "The library file LOAD-IMPELLER-LIBRARY loaded, when the ASDF component loaded none.")

(defun impeller-platform ()
  "The overlay pair of this image, such as \"windows-amd64\"."
  (asdf-native:host-pair))

(defun impeller-overlay ()
  "The overlay directory of this platform, relative to the system: \"lib/<pair>/\"."
  (format nil "lib/~A/" (impeller-platform)))

(defun impeller-library-path ()
  "The Impeller library file that is loaded, or NIL."
  (or (asdf-native:library-loaded-path "cl-stack-impeller" "impeller")
      *loaded-library*))

(defun search-directories (directory)
  "DIRECTORY alone when given, else the three places of the contract in order."
  (if directory
      (list (uiop:ensure-directory-pathname directory))
      (let ((root (asdf:system-source-directory "cl-stack-impeller"))
            (override (uiop:getenvp "CL_STACK_IMPELLER_NATIVE")))
        (append (and override (list (uiop:ensure-directory-pathname override)))
                (list (merge-pathnames "native/" root)
                      (merge-pathnames (impeller-overlay) root))))))

(defun find-impeller-library (directory)
  "The first library file that exists, or NIL; and every pathname looked for."
  (let ((tried (loop for place in (search-directories directory)
                     append (loop for name in (asdf-native:file-name-variants "impeller")
                                  collect (merge-pathnames name place)))))
    (values (find-if #'uiop:file-exists-p tried) tried)))

(defun same-file-p (path other)
  "True when the truenames PATH and OTHER name one file. Windows file names are
case-insensitive, and TRUENAME there keeps the case it was given."
  (or (uiop:pathname-equal path other)
      (and (uiop:os-windows-p)
           (string-equal (uiop:native-namestring path) (uiop:native-namestring other)))))

(defun open-library (file)
  "Make FILE the loaded Impeller library and return the loaded pathname. The file
that is loaded is not opened again. A file the linker refuses is CFFI's
LOAD-FOREIGN-LIBRARY-ERROR, with the linker's message."
  (let ((path (truename file))
        (loaded (impeller-library-path)))
    (cond ((null loaded)
           (with-impeller-float-traps (cffi:load-foreign-library path))
           (setf *loaded-library* path))
          ((same-file-p path (truename loaded))
           loaded)
          (t
           (error 'impeller-library-already-loaded :loaded loaded :requested path)))))

(defun load-impeller-library (&key directory)
  "Load the Impeller library and return its pathname. With no DIRECTORY the search
is $CL_STACK_IMPELLER_NATIVE, native/, lib/<pair>/ of the system; with one, only
there. No file: IMPELLER-LIBRARY-NOT-FOUND, with the restarts USE-VALUE (a library
file to load), RETRY (search again) and CONTINUE (return NIL). A file given to
USE-VALUE that does not exist signals it again, with the same restarts."
  (let ((named nil))
    (loop
      (multiple-value-bind (found tried)
          (if named
              (values (and (uiop:file-exists-p named) named) (list named))
              (find-impeller-library directory))
        (when found
          (return (open-library found)))
        (restart-case
            (error 'impeller-library-not-found :platform (impeller-platform)
                                               :overlay (impeller-overlay)
                                               :tried tried)
          (use-value (file)
            :report "Load a library file you name."
            :interactive (lambda ()
                           (format *query-io* "~&Impeller library file: ")
                           (finish-output *query-io*)
                           (list (pathname (read-line *query-io*))))
            (setf named (merge-pathnames file)))
          (retry ()
            :report "Search for the Impeller library again."
            (setf named nil))
          (continue ()
            :report "Go on without the Impeller library."
            (return nil)))))))

;; At ASDF load: the component found no library, so search as
;; LOAD-IMPELLER-LIBRARY does and signal what it signals.
(unless (impeller-library-path)
  (load-impeller-library))
