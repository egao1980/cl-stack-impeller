(defsystem "cl-stack-impeller"
  :version "1.4.0.0"
  :description "CFFI binding and native overlays for Impeller, Flutter's 2D renderer, through its standalone C interface"
  :author "Nikolai Matiushev"
  :license "MIT"
  :defsystem-depends-on ("asdf-native")
  :depends-on ("cffi")
  :serial t
  :pathname "src"
  :components ((:file "package")
               ;; $CL_STACK_IMPELLER_NATIVE, native/ (overlay), lib/<os>-<arch>/ (checkout).
               ;; Not optional and no :system fall-back: Impeller refuses a caller whose
               ;; header version differs from the library's, so a missing library is an
               ;; error at load.
               (:native-library "impeller" :env "CL_STACK_IMPELLER_NATIVE"))
  :in-order-to
  ((test-op (test-op "cl-stack-impeller/tests")))
  ;; Overlays: lib/<os>-<arch>/ per platform, from the :native-library component.
  :properties (:cl-repo (:provides ("cl-stack-impeller"))))

;; The contract tests of slice UI1 (.team-solve/task.md). "cl-stack-impeller/generator"
;; is the binding generator that slice adds; cl-stack-sdl3 gives the tests their
;; window and their OpenGL ES context, and is a dependency of the tests only.
(defsystem "cl-stack-impeller/tests"
  :depends-on ("cl-stack-impeller"
               "cl-stack-impeller/generator"
               "cl-stack-sdl3"
               "cffi"
               "float-features"
               (:version "rove" "0.15.1")
               (:version "rove-fixtures" "0.1.2"))
  :pathname "tests"
  :serial t
  :components ((:file "package")
               (:file "support")
               (:file "library-test")
               (:file "bindings-test")
               (:file "handles-test")
               (:file "text-test")
               (:file "gl-test")
               (:file "frame-test"))
  :perform (test-op (o c)
                    (unless (symbol-call :rove :run c)
                      (error "tests failed for ~A" (component-name c)))))
