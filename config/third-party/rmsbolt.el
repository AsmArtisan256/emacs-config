;; -*- lexical-binding: t; -*-

(use-package rmsbolt
  :straight t
  :defer t
  :commands (rmsbolt rmsbolt-mode rmsbolt-starter)
  :config
  ;; Upstream RMSbolt bugfix: `rmsbolt--handle-c-compile-cmd' extracts `(dir cmd)'
  ;; from compile_commands.json but omits setting `rmsbolt-default-directory' to `dir'.
  ;; Without this, compilation runs inside `/tmp/rmsbolt-XXXXXX/' where relative paths
  ;; (e.g. `src/main.c', `-Iinclude') fail with "No such file or directory".
  (defun my-rmsbolt--handle-c-compile-cmd-fix (orig-fn src-buffer)
    (let ((result (funcall orig-fn src-buffer)))
      (if result
          (when-let* ((ccj "compile_commands.json")
                      (buf-file (buffer-file-name src-buffer))
                      (compile-cmd-file (locate-dominating-file buf-file ccj))
                      (full-ccj (expand-file-name ccj compile-cmd-file))
                      (parsed (rmsbolt--parse-compile-commands full-ccj (file-local-name buf-file)))
                      (dir (cl-first parsed)))
            (with-current-buffer src-buffer
              (setq-local rmsbolt-default-directory (file-name-as-directory dir))))
        (with-current-buffer src-buffer
          (unless rmsbolt-default-directory
            (let ((root (or (and (fboundp 'projectile-project-root) (projectile-project-root))
                            (and (fboundp 'project-current) (project-current) (project-root (project-current)))
                            (and (buffer-file-name) (file-name-directory (buffer-file-name))))))
              (when root
                (setq-local rmsbolt-default-directory (file-name-as-directory (expand-file-name root))))))))
      result))

  (advice-add 'rmsbolt--handle-c-compile-cmd :around #'my-rmsbolt--handle-c-compile-cmd-fix)

  ;; Quit function: close output window, kill output buffer, disable rmsbolt-mode
  (defun my/rmsbolt-quit ()
    "Quit RMSbolt: close output window, kill output buffer, and disable `rmsbolt-mode'."
    (interactive)
    (let* ((output-buf (get-buffer rmsbolt-output-buffer))
           (src-buf (or (and output-buf (buffer-local-value 'rmsbolt-src-buffer output-buf))
                        (and (bound-and-true-p rmsbolt-mode) (current-buffer)))))
      (when (and src-buf (buffer-live-p src-buf))
        (with-current-buffer src-buf
          (when (bound-and-true-p rmsbolt-mode)
            (rmsbolt-mode -1))))
      (when (and output-buf (buffer-live-p output-buf))
        (let ((win (get-buffer-window output-buf)))
          (when win (delete-window win)))
        (kill-buffer output-buf))))

  ;; Make *rmsbolt-output* read-only and bind `q' to quit
  (defun my-rmsbolt--handle-finish-compile-ro-advice (orig-fn buffer str &rest args)
    (let ((inhibit-read-only t))
      (apply orig-fn buffer str args))
    (when-let ((out-buf (get-buffer rmsbolt-output-buffer)))
      (with-current-buffer out-buf
        (read-only-mode 1)
        (local-set-key (kbd "q") #'my/rmsbolt-quit))))

  (advice-add 'rmsbolt--handle-finish-compile :around #'my-rmsbolt--handle-finish-compile-ro-advice)

  ;; Also bind `C-c C-k' in `rmsbolt-mode-map' to quit from source buffer
  (define-key rmsbolt-mode-map (kbd "C-c C-k") #'my/rmsbolt-quit))
