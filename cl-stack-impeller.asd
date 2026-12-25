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
  ;; Overlays: lib/<os>-<arch>/ per platform, from the :native-library component.
  :properties (:cl-repo (:provides ("cl-stack-impeller"))))
