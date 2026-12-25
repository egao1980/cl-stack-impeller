(in-package #:cl-stack-impeller/tests)

;;; The native library: found in the overlay and loaded at ASDF load, its
;;; version checked against the header's, the conditions and their restarts.

;; First on purpose: nothing in this suite has asked for the library yet.
(deftest library-is-loaded-from-the-overlay-at-asdf-load
  (let ((path (impeller:impeller-library-path)))
    (ok (pathnamep path) "impeller-library-path is a pathname once the system is loaded")
    (ok (uiop:absolute-pathname-p path) "the library was loaded by an absolute path")
    (ok (probe-file path) "the loaded library file exists")
    (ok (member (uiop:pathname-directory-pathname (truename path)) (overlay-directories)
                :test #'uiop:pathname-equal)
        "it comes from $CL_STACK_IMPELLER_NATIVE, native/ or lib/<platform>/, not from the system search path")
    (ok (cffi:foreign-symbol-pointer "ImpellerGetVersion")
        "Impeller's symbols resolve with no further call")
    (ok (equal (truename path) (truename (impeller:load-impeller-library)))
        "load-impeller-library with no directory returns the loaded library")))

(deftest platform-is-an-overlay-pair
  (let ((platform (impeller:impeller-platform)))
    (ok (stringp platform))
    (ok (member platform *supported-platforms* :test #'string=)
        "a pair cl-stack-impeller ships an overlay for")))

(deftest the-main-system-needs-no-window-library
  (let ((dependencies (asdf:system-depends-on (asdf:find-system "cl-stack-impeller"))))
    (ok (member "cffi" dependencies :test #'equal))
    (ok (notany (lambda (dependency) (search "sdl" (princ-to-string dependency) :test #'char-equal))
                dependencies)
        "cl-stack-impeller does not depend on cl-stack-sdl3: the caller brings the GL context")
    (ok (subsetp dependencies '("cffi" "float-features" "bordeaux-threads" "asdf-native") :test #'equal)
        "its dependencies are among cffi, float-features and bordeaux-threads")))

(deftest version-matches-the-pin
  (ok (string= "1.4.0" (header-version)) "the vendored header is Impeller 1.4.0")
  (ok (eql #x20404000 (packed-version 1 1 4 0)) "IMPELLER_VERSION of that header, packed")
  (ok (eql #x20404000 (ffi:impeller-get-version)) "ImpellerGetVersion of the loaded library")
  (ok (eql #x20404000 ffi:+impeller-version+) "the bindings carry IMPELLER_VERSION")
  (ok (string= (header-version) (ffi:impeller-header-version))
      "the bindings record the Impeller version they were generated from")
  (ok (equal "1.4.0" (impeller:check-impeller-version))
      "check-impeller-version returns the library's version when it is the header's")
  (ok (equal "1.4.0" (impeller:check-impeller-version "1.4.0")))
  (ok (prefix-p "1.4.0." (asdf:component-version (asdf:find-system "cl-stack-impeller")))
      "the system version is the Impeller version plus the package revision"))

(deftest version-mismatch-is-an-error-with-continue
  (ok (signals (setf *sink* (impeller:check-impeller-version "9.9.9"))
          'impeller:impeller-version-mismatch))
  (ok (signals (setf *sink* (impeller:check-impeller-version "9.9.9")) 'impeller:impeller-error))
  (ok (signals (setf *sink* (impeller:check-impeller-version "1.4"))
          'impeller:impeller-version-mismatch)
      "a prefix of the version is not the version")
  (ok (signals (setf *sink* (impeller:check-impeller-version "1.4.00"))
          'impeller:impeller-version-mismatch)
      "versions are compared as strings")
  (ok (signals (setf *sink* (impeller:check-impeller-version "1.4.0.0"))
          'impeller:impeller-version-mismatch)
      "the system version is not the library version")
  (let ((seen nil) (restarts '()) (result :unset))
    (handler-bind ((impeller:impeller-version-mismatch
                     (lambda (condition)
                       (setf seen condition
                             restarts (mapcar #'restart-name (compute-restarts condition)))
                       (continue condition))))
      (setf result (impeller:check-impeller-version "9.9.9")))
    (ok seen "the handler saw the condition")
    (ok (typep seen 'error))
    (ok (member 'continue restarts) "restart continue")
    (ok (equal "9.9.9" (impeller:impeller-version-mismatch-expected seen)))
    (ok (equal "1.4.0" (impeller:impeller-version-mismatch-actual seen)))
    (ok (search "9.9.9" (princ-to-string seen)) "the report names the version asked for")
    (ok (search "1.4.0" (princ-to-string seen)) "and the version loaded")
    (ok (equal "1.4.0" result) "continue accepts the loaded library and returns its version")))

(deftest missing-library-is-an-error-naming-platform-and-overlay
  (call-with-empty-directory
   (lambda (directory)
     (let ((seen nil) (restarts '()) (result :unset))
       (handler-bind ((impeller:impeller-library-not-found
                        (lambda (condition)
                          (setf seen condition
                                restarts (mapcar #'restart-name (compute-restarts condition)))
                          (continue condition))))
         (setf result (impeller:load-impeller-library :directory directory)))
       (ok seen "an empty directory signals impeller-library-not-found")
       (ok (typep seen 'impeller:impeller-error))
       (ok (typep seen 'error))
       (let ((platform (impeller:impeller-library-not-found-platform seen))
             (overlay (impeller:impeller-library-not-found-overlay seen))
             (tried (impeller:impeller-library-not-found-tried seen))
             (report (princ-to-string seen)))
         (ok (equal (impeller:impeller-platform) platform) "the condition carries the platform pair")
         (ok (equal (format nil "lib/~A/" (impeller:impeller-platform)) overlay)
             "the condition carries the overlay directory of this platform")
         (ok (and (consp tried) (every #'pathnamep tried)) "it lists the files it looked for")
         (ok (every (lambda (path) (uiop:subpathp path directory)) tried)
             "with :directory it looks nowhere else")
         (ok (search platform report) "the report names the platform")
         (ok (search overlay report) "the report names the overlay")
         (ok (search "cl-stack-impeller" report) "the report names the system"))
       (ok (member 'use-value restarts) "restart use-value")
       (ok (member 'continue restarts) "restart continue")
       (ok (member 'impeller:retry restarts) "restart retry")
       (ok (null result) "continue returns NIL: nothing was loaded")))))

(deftest missing-library-use-value-loads-the-given-file
  (call-with-empty-directory
   (lambda (directory)
     (let ((loaded (impeller:impeller-library-path)) (result :unset))
       (handler-bind ((impeller:impeller-library-not-found
                        (lambda (condition)
                          (use-value loaded condition))))
         (setf result (impeller:load-impeller-library :directory directory)))
       (ok (pathnamep result) "use-value returns the pathname it loaded")
       (ok (equal (truename loaded) (truename result)))
       (ok (equal (truename loaded) (truename (impeller:impeller-library-path)))
           "impeller-library-path still names the loaded library")))))

(deftest missing-library-retry-searches-again
  (call-with-empty-directory
   (lambda (directory)
     (let ((signals 0) (result :unset))
       (handler-bind ((impeller:impeller-library-not-found
                        (lambda (condition)
                          (incf signals)
                          (if (= signals 1)
                              (invoke-restart (find-restart 'impeller:retry condition))
                              (continue condition)))))
         (setf result (impeller:load-impeller-library :directory directory)))
       (ok (= 2 signals) "retry searched the directory again and signalled again")
       (ok (null result))))))

(deftest float-traps-are-masked-inside-the-wrapper
  (ok (macro-function 'impeller:with-impeller-float-traps) "with-impeller-float-traps is a macro")
  (let ((quotient (impeller:call-with-impeller-float-traps (lambda () (/ 1d0 *zero*)))))
    (ok (float-features:float-infinity-p quotient)
        "division by zero gives an infinity and does not trap"))
  (let ((quotient (impeller:with-impeller-float-traps (/ 1d0 *zero*))))
    (ok (float-features:float-infinity-p quotient) "the macro masks the same traps"))
  (ok (equal '(1 2) (multiple-value-list
                     (impeller:call-with-impeller-float-traps (lambda () (values 1 2)))))
      "the wrapper returns the thunk's values")
  (ok (equal '(1 2) (multiple-value-list (impeller:with-impeller-float-traps (values 1 2))))))
