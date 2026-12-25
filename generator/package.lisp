(defpackage #:cl-stack-impeller.generator
  (:use #:cl)
  (:documentation "Writes src/bindings.lisp from the vendored Impeller header. A development tool: cl-stack-impeller does not load it.")
  (:export #:include-directory
           #:bindings-file
           #:bound-headers
           #:generate-bindings
           #:write-bindings-file))
