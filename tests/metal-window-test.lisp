(in-package #:cl-stack-impeller/tests)

;;; The CAMetalLayer a window library gives for its window, here SDL's for a window that
;;; stays hidden. The drawing itself is checked by reading back in "metal-test". SDL makes
;;; the process an application, which can take the focus: only where nobody looks.

(deftest the-layer-of-a-hidden-window-is-drawn-and-presented
  (if (not (and (metal-platform-p) (equal "1" (uiop:getenv "CL_STACK_UI_MAY_SHOW"))))
      (skip "macOS only, with CL_STACK_UI_MAY_SHOW=1")
      (impeller:with-impeller-float-traps
        (sdl3:open-sdl3 :subsystems '(:video :events))
        (unwind-protect
             (let ((window (sdl:sdl-create-window "cl-stack-impeller test" 64 48
                                                  (logior sdl:+sdl-window-hidden+
                                                          sdl:+sdl-window-metal+))))
               (when (cffi:null-pointer-p window)
                 (error "SDL_CreateWindow: ~A" (sdl:sdl-get-error)))
               (let ((view (sdl:sdl-metal-create-view window)))
                 (when (cffi:null-pointer-p view)
                   (error "SDL_Metal_CreateView: ~A" (sdl:sdl-get-error)))
                 (impeller:with-impeller-context (context :metal)
                   (with-boxes (display-list '((0 0 64 48 (1 2 3 255))))
                     (let* ((start (get-internal-real-time))
                            (answers (loop repeat 3
                                           collect (impeller:draw-display-list
                                                    context (sdl:sdl-metal-get-layer view) display-list
                                                    :width 128 :height 96))))
                       ;; A hidden window may have no drawable: then NIL, never an error or a hang.
                       (ok (every (lambda (answer) (member answer '(t nil))) answers)
                           (format nil "three frames: ~S" answers))
                       (ok (< (milliseconds-since start) 10000)
                           (format nil "in ~D ms" (milliseconds-since start))))))
                 (sdl:sdl-metal-destroy-view view))
               (sdl:sdl-destroy-window window))
          (sdl3:close-sdl3)))))
