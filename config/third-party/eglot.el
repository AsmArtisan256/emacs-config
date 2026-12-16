;; -*- lexical-binding: t; -*-

(defun eglot-clangd-find-other-file (&optional new-window)
  "Switch between C/C++ source and header file using clangd LSP (falls back to `ff-find-other-file`)."
  (interactive "P")
  (let* ((server (and (fboundp 'eglot-current-server) (eglot-current-server)))
         (uri (and (buffer-file-name) (fboundp 'eglot-path-to-uri) (eglot-path-to-uri (buffer-file-name))))
         (target (and server uri
                      (ignore-errors
                        (jsonrpc-request server
                                         :textDocument/switchSourceHeader
                                         (list :uri uri))))))
    (if (and target (not (string-empty-p target)))
        (let ((file (eglot-uri-to-path target)))
          (if new-window
              (find-file-other-window file)
            (find-file file)))
      (ff-find-other-file new-window))))

;; eglot
(use-package eglot
  :straight (:type built-in)
  :ensure t
  :defer t
  :bind (("C-; a"   . eglot-code-actions)
	       ("C-; R"   . eglot-rename)
	       ("C-; f"   . eglot-format)
	       ("C-; e"   . flymake-show-diagnostics-buffer)
	       ("C-; d"   . eglot-find-declaration)
	       ("C-; D"   . xref-find-definitions)
	       ("C-; i"   . eglot-find-implementation)
	       ("C-; t"   . eglot-find-typeDefinition)
	       ("C-; r"   . xref-find-references)
	       ("C-; p"   . xref-go-back)
	       ("C-; n"   . xref-go-forward)
	       ("C-; x a" . xref-find-apropos-at-point)
	       ("C-c o"   . eglot-clangd-find-other-file)
	       :map eglot-mode-map
	       ("M-n"     . flymake-goto-next-error)
	       ("M-p"     . flymake-goto-prev-error))
  :hook
  (((c-mode c++-mode c-ts-mode c++-ts-mode python-mode python-ts-mode zig-mode) . eglot-ensure))
  :custom
  ;; disable events buffer - SO ANNOYING!!!1!
  (eglot-events-buffer-size 0)

  ;; for non project files
  (eglot-extend-to-xref t)
  (eglot-autoreconnect nil)
  (eglot-connect-timeout nil)
  (eglot-sync-connect nil)
  :config
  ;; performance boost
  (fset #'jsonrpc--log-event #'ignore)

  (add-to-list 'completion-category-overrides '(eglot (styles orderless)))
  (add-to-list 'completion-category-overrides '(eglot-capf (styles orderless)))

  (advice-add 'eglot-completion-at-point :around #'cape-wrap-buster)

  (defun my/lsp-mode ()
    ;; disable inlay hints
    (eglot-inlay-hints-mode -1))

  (add-hook 'eglot-managed-mode-hook 'my/lsp-mode)

  ;; another way of disabling inlay hints
  (setq eglot-ignored-server-capabilities '(:inlayHintProvider))

  ;; this was fucking up c-mode where { | } and RET would put the cursor one line
  ;; under!
  (add-to-list 'eglot-ignored-server-capabilities :documentOnTypeFormattingProvider)

  ;; server programs
  (add-to-list 'eglot-server-programs
	             '((c++-mode c-mode cc-mode c-ts-mode c++-ts-mode)
		             "clangd"
		             "-j=12"
		             "--pch-storage=memory"
		             "--background-index"
		             "--clang-tidy"
		             "--completion-style=bundled"
		             "--header-insertion=never"
		             "--header-insertion-decorators"))

  (defun my/python-find-env ()
    "Find local virtualenv or pyenv prefix for the current buffer."
    (let ((venv-dir nil)
          (dir (or (and (buffer-file-name) (file-name-directory (buffer-file-name)))
                   default-directory)))
      (when dir
        (cl-some (lambda (name)
                   (when-let* ((root (locate-dominating-file
                                      dir
                                      (lambda (d)
                                        (file-exists-p (expand-file-name (concat name "/pyvenv.cfg") d))))))
                     (setq venv-dir (directory-file-name (expand-file-name name root)))))
                 '(".venv" "venv" ".env" "env")))
      (or (and venv-dir (cons 'venv venv-dir))
          (when (executable-find "pyenv")
            (let ((prefix (string-trim (shell-command-to-string "pyenv prefix 2>/dev/null"))))
              (when (and (not (string-empty-p prefix))
                         (not (string= prefix "/usr"))
                         (file-directory-p (expand-file-name "bin" prefix)))
                (cons (if (file-exists-p (expand-file-name "pyvenv.cfg" prefix))
                          'venv
                        'pyenv)
                      (directory-file-name prefix))))))))

  (defun my/eglot-ty-contact (&optional _interactive _project)
    "Return Eglot contact for `ty server' with active venv or pyenv in environment."
    (let ((env-info (my/python-find-env)))
      (pcase env-info
        (`(venv . ,dir)
         (list "env"
               (concat "VIRTUAL_ENV=" dir)
               (concat "PATH=" (expand-file-name "bin" dir) ":" (or (getenv "PATH") ""))
               "ty" "server"))
        (`(pyenv . ,dir)
         (list "env"
               (concat "PATH=" (expand-file-name "bin" dir) ":" (or (getenv "PATH") ""))
               "ty" "server"))
        (_ '("ty" "server")))))

  (add-to-list 'eglot-server-programs '((python-mode python-ts-mode) . my/eglot-ty-contact))

  (defun my/do-then-quit (&rest args)
    "Execute function and quit window."
    (let ((win (selected-window)))
      (apply (car args) (cdr args))
      (quit-window nil win)))

  (advice-add #'xref-goto-xref :around #'my/do-then-quit)

  ;; Extract clean signature for echo area instead of clangd's "function foo" title
  (defun my/eglot-extract-signature (info)
    "Extract clean, single-line signature from hover markup INFO."
    (when (stringp info)
      (save-match-data
        (when (string-match "```[A-Za-z0-9_+-]*\n\\(\\(?:[^\0]\\)*?\\)\n```" info)
          (let* ((raw (match-string 1 info))
                 ;; Strip trailing comment sections (e.g. "// Expands to\n...")
                 (decl (car (split-string raw "\n[ \t]*//")))
                 ;; Collapse newlines and surrounding indentation into a single line
                 (one-line (string-trim (replace-regexp-in-string "\n[ \t]*" " " decl))))
            (setq one-line (replace-regexp-in-string "( " "(" one-line))
            (setq one-line (replace-regexp-in-string " )" ")" one-line))
            ;; Ensure characters aren't invisible in echo area
            (remove-text-properties 0 (length one-line) '(invisible nil) one-line)
            (unless (string-empty-p one-line)
              one-line))))))

  (defun my/eglot-hover-signature-advice (orig-fn cb-fn &rest args)
    "Advise `eglot-hover-eldoc-function' to display function signature in the echo area."
    (let ((wrapped-cb
           (lambda (info &rest plist)
             (let ((sig (my/eglot-extract-signature info)))
               (if sig
                   (apply cb-fn info (plist-put (copy-sequence plist) :echo sig))
                 (apply cb-fn info plist))))))
      (apply orig-fn wrapped-cb args)))

  (advice-add #'eglot-hover-eldoc-function :around #'my/eglot-hover-signature-advice))

;; for C/C++ definitions
(use-package eglot-inactive-regions
  :straight t
  :after (eglot)
  :custom
  (eglot-inactive-regions-style 'darken-foreground)
  (eglot-inactive-regions-opacity 0.4)
  :config
  (eglot-inactive-regions-mode 1))

(use-package eglot-hierarchy
  :straight (:host github :repo "dolmens/eglot-hierarchy")
  :after (eglot)
  :bind (:map eglot-mode-map
              ("C-c C-h c" . eglot-hierarchy-call-hierarchy)
              ("C-c C-h t" . eglot-hierarchy-type-hierarchy)))

(use-package consult-eglot
  :after (consult eglot)
  :bind (:map eglot-mode-map
              ("C-M-." . consult-eglot-symbols)))

(use-package yasnippet
  :diminish yas-minor-mode
  :bind ("M-e" . yas-expand)
  :hook ((prog-mode org-mode text-mode) . yas-minor-mode)
  :config
  (yas-reload-all)
  (setq hippie-expand-try-functions-list
        '(yas/hippie-try-expand
          try-complete-file-name-partially
          try-expand-all-abbrevs
          try-expand-dabbrev
          try-expand-dabbrev-all-buffers
          try-expand-dabbrev-from-kill
          try-complete-lisp-symbol-partially
          try-complete-lisp-symbol)))

(use-package yasnippet-snippets
  :defer t)

;; Yasnippet Completion At Point Function
(use-package yasnippet-capf
  :after (cape eglot)
  :commands yasnippet-capf
  :functions cape-capf-super eglot-completion-at-point my-eglot-capf-with-yasnippet
  :init
  (add-to-list 'completion-at-point-functions #'yasnippet-capf)

  ;; To integrate `yasnippet-capf' with `eglot' completion
  ;; https://github.com/minad/corfu/wiki#making-a-cape-super-capf-for-eglot
  (defun my-eglot-capf-with-yasnippet ()
    (setq-local completion-at-point-functions
                (list
	               (cape-capf-super
		              #'eglot-completion-at-point
		              #'yasnippet-capf))))
  (add-hook 'eglot-managed-mode-hook #'my-eglot-capf-with-yasnippet))
