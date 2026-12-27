(defpackage #:cl-stack-impeller/tests
  (:use #:cl #:rove)
  ;; "window" adds the nicknames of cl-stack-sdl3: the headless tests load without it.
  (:local-nicknames (#:impeller #:cl-stack-impeller)
                    (#:ffi #:cl-stack-impeller.ffi)
                    (#:gen #:cl-stack-impeller.generator)))
