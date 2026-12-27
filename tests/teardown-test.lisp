(in-package #:cl-stack-impeller/tests)

;;; The end of a session after a layer (cl-stack-impeller#4). Impeller draws a layer it
;;; cannot fold away into a framebuffer of its own and keeps it when its context is
;;; released; destroying the GL context then killed the process. The first tests look at the
;;; GL names; the last runs whole sessions in a child process, which must live to say so.

(defun live-framebuffers (&optional (limit 512))
  "The names from 1 to LIMIT the current GL context calls framebuffers."
  (loop for name from 1 to limit
        when (plusp (gl "glIsFramebuffer" :unsigned-int name :uint8))
          collect name))

(defun layer-display-list ()
  "A half transparent layer over two overlapping rectangles. The caller releases it."
  (impeller:with-impeller-handles
      ((builder :display-list-builder (ffi:impeller-display-list-builder-new (cffi:null-pointer)))
       (paint :paint (ffi:impeller-paint-new))
       (layer-paint :paint (ffi:impeller-paint-new)))
    (cffi:with-foreign-objects ((color '(:struct ffi:impeller-color))
                                (rect '(:struct ffi:impeller-rect)))
      (ffi:impeller-paint-set-color layer-paint (set-color color 0.0 0.0 0.0 0.5))
      (ffi:impeller-paint-set-color paint (set-color color 0.85 0.1 0.1))
      (ffi:impeller-display-list-builder-save-layer
       builder (set-rect rect 0.0 0.0 64.0 64.0) layer-paint (cffi:null-pointer))
      (ffi:impeller-display-list-builder-draw-rect builder (set-rect rect 0.0 0.0 40.0 40.0) paint)
      (ffi:impeller-display-list-builder-draw-rect builder (set-rect rect 20.0 20.0 40.0 40.0) paint)
      (ffi:impeller-display-list-builder-restore builder))
    (let ((display-list (ffi:impeller-display-list-builder-create-display-list-new builder)))
      (when (cffi:null-pointer-p display-list)
        (error "ImpellerDisplayListBuilderCreateDisplayListNew gave NULL."))
      display-list)))

(defun draw-layer (context)
  "Draw the layer to the window's framebuffer with CONTEXT."
  (impeller:with-impeller-handles ((display-list :display-list (layer-display-list)))
    (draw-frame context 0 display-list)))

(defun run-layer-sessions (count)
  "COUNT whole sessions, one after another, each with a layer in its only frame. Returns when
the GL context, the window and SDL of the last are gone."
  (loop repeat count
        do (call-with-gl-window
            +frame-width+ +frame-height+
            (lambda (window)
              (declare (ignore window))
              (impeller:with-opengl-es-context (context #'resolve)
                (draw-layer context))))))

(deftest-gl a-context-leaves-no-framebuffer-of-its-own
  (call-with-gl-window
   +frame-width+ +frame-height+
   (lambda (window)
     (declare (ignore window))
     (let ((own (impeller:make-framebuffer #'resolve 8 8)) (during nil))
       (impeller:unbind-framebuffer own)
       (ok (equal '(:a :b)
                  (multiple-value-list
                   (impeller:with-opengl-es-context (context #'resolve)
                     (ok (eq t (draw-layer context)))
                     (setf during (live-framebuffers))
                     (values :a :b))))
           "the values are the body's")
       (ok (< 1 (length during)) "the layer was drawn into a framebuffer of Impeller's")
       (ok (equal (list (impeller:framebuffer-name own)) (live-framebuffers))
           "afterwards only the caller's framebuffer is alive")
       (ok (eq t (impeller:destroy-framebuffer own)))
       (ok (= +gl-no-error+ (gl-error)) "no GL error is left")
       ;; What is left would kill this process with the GL context: a failed test must not.
       (delete-every-framebuffer)))))

(defun delete-every-framebuffer ()
  "Delete the framebuffers a failing test left, with GL calls of the tests' own."
  (cffi:with-foreign-object (name :unsigned-int)
    (dolist (live (live-framebuffers))
      (setf (cffi:mem-ref name :unsigned-int) live)
      (gl "glDeleteFramebuffers" :int 1 :pointer name :void))))

(deftest-gl a-context-is-cleaned-up-after-a-non-local-exit
  (call-with-gl-window
   +frame-width+ +frame-height+
   (lambda (window)
     (declare (ignore window))
     (ok (eq :out (catch 'out
                    (impeller:with-opengl-es-context (context #'resolve)
                      (draw-layer context)
                      (throw 'out :out)))))
     (ok (null (live-framebuffers)))
     (delete-every-framebuffer))))

(deftest-gl leftover-framebuffers-are-deleted-by-name
  (call-with-gl-window
   +frame-width+ +frame-height+
   (lambda (window)
     (declare (ignore window))
     (let ((kept (impeller:make-framebuffer #'resolve 8 8))
           (left (impeller:make-framebuffer #'resolve 8 8)))
       (ok (eql 1 (impeller:delete-leftover-framebuffers
                   #'resolve :keep (list (impeller:framebuffer-name kept))))
           "how many it deleted")
       (ok (equal (list (impeller:framebuffer-name kept)) (live-framebuffers)))
       (ok (eql 0 (impeller:delete-leftover-framebuffers
                   #'resolve :keep (list (impeller:framebuffer-name kept)))))
       (ok (signals (impeller:delete-leftover-framebuffers (constantly nil))
                    'impeller:impeller-call-error)
           "a GL function the resolver does not have")
       (impeller:destroy-framebuffer left)
       (impeller:destroy-framebuffer kept)))))

(defun child-form ()
  "What the child process evaluates: the systems of this image, then three layer sessions."
  (let ((directories (remove-duplicates
                      (loop for name in (asdf:registered-systems)
                            for directory = (ignore-errors (asdf:system-source-directory name))
                            when directory collect (namestring directory))
                      :test #'equal)))
    `(progn
       (asdf:initialize-source-registry
        '(:source-registry
          ,@(loop for directory in directories collect `(:directory ,directory))
          :ignore-inherited-configuration))
       (asdf:load-system "cl-stack-impeller/tests")
       (uiop:symbol-call "CL-STACK-IMPELLER/TESTS" "RUN-LAYER-SESSIONS" 3)
       (format t "~&three sessions ended~%")
       (finish-output)
       (uiop:quit 0))))

(deftest-gl a-session-that-ends-on-a-layer-does-not-end-the-process
  #-sbcl
  (skip "the child's command line is SBCL's")
  #+sbcl
  (uiop:with-temporary-file (:stream stream :pathname script :type "lisp" :direction :output)
    (with-standard-io-syntax
      (format stream "(require :asdf)~%")
      (prin1 (child-form) stream))
    :close-stream
    (multiple-value-bind (output error-output status)
        (uiop:run-program (list sb-ext:*runtime-pathname* "--noinform" "--no-sysinit" "--no-userinit"
                                "--disable-debugger" "--load" (uiop:native-namestring script))
                          :output :string :error-output :string :ignore-error-status t)
      (ok (eql 0 status) (format nil "the child's exit status: ~S" status))
      (ok (search "three sessions ended" output) "it outlived three GL contexts")
      (unless (eql 0 status)
        (diag (subseq error-output (max 0 (- (length error-output) 2000))))))))
