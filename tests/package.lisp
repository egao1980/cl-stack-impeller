(defpackage #:cl-stack-impeller/tests
  (:use #:cl #:rove)
  (:local-nicknames (#:impeller #:cl-stack-impeller)
                    (#:ffi #:cl-stack-impeller.ffi)
                    (#:gen #:cl-stack-impeller.generator)
                    (#:sdl3 #:cl-stack-sdl3)
                    (#:sdl #:cl-stack-sdl3.ffi)))
