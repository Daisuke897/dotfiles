;;; init.el --- Summary -*- lexical-binding: t; -*-
;;; Commentary:
;;; my init file of Emacs
;;; Code:

(add-hook 'find-file-hook (lambda () (setq buffer-read-only t)))

(global-display-line-numbers-mode 1)

;; Highlight the current line in programming and text buffers.
(add-hook 'prog-mode-hook #'hl-line-mode)
(add-hook 'text-mode-hook #'hl-line-mode)

;; Hide line numbers in shell / terminal buffers.
(dolist (hook '(vterm-mode-hook
                eshell-mode-hook
                shell-mode-hook
                term-mode-hook
                comint-mode-hook))
  (add-hook hook (lambda () (display-line-numbers-mode -1))))

(setq read-process-output-max (* 1024 1024))

(setq-default delete-trailing-lines t)
(add-hook 'before-save-hook 'delete-trailing-whitespace)

(column-number-mode 1)

;; Ask before C-x C-c.  `confirm-kill-emacs' does not fire for emacsclient
;; frames (the daemon keeps running), so advise the command itself.
(define-advice save-buffers-kill-terminal (:before-while (&rest _) confirm)
  "Ask for confirmation before closing the frame or quitting Emacs."
  (y-or-n-p "Really quit? "))

(set-language-environment "UTF-8")

(eval-when-compile
  (require 'use-package))

(defvar my/local-variable-permissions-file
  (expand-file-name "local-variable-permissions.el" user-emacs-directory)
  "File storing remembered local-variable permissions outside Custom's main file.")

(defun my/custom-save-local-variable-permissions (save-variables &rest args)
  "Save local-variable permissions separately before calling SAVE-VARIABLES.
Forward ARGS unchanged.  Temporarily hide the permission list's saved
value so other Custom settings keep their usual destination."
  (let ((saved (get 'safe-local-variable-values 'saved-value)))
    (when saved
      (make-directory (file-name-directory my/local-variable-permissions-file) t)
      (with-temp-file my/local-variable-permissions-file
        (insert ";;; Local-variable permissions -*- lexical-binding: t; -*-\n")
        (let ((print-length nil)
              (print-level nil))
          (prin1 `(custom-set-variables
                   '(safe-local-variable-values ,(car saved)))
                 (current-buffer)))
        (insert "\n")))
    (cl-letf (((get 'safe-local-variable-values 'saved-value) nil))
      (apply save-variables args))))

(with-eval-after-load 'cus-edit
  (advice-add 'custom-save-variables :around
              #'my/custom-save-local-variable-permissions))

;; The daemon is started by launchd (home-manager) without a login shell, so
;; it only sees a minimal PATH.  Import PATH etc. from the user's shell.
(use-package exec-path-from-shell
  :if (eq system-type 'darwin)
  :demand t
  :custom
  (exec-path-from-shell-variables '("PATH" "MANPATH"))
  :config
  (exec-path-from-shell-initialize))

(let ((nix-bin (expand-file-name "~/.nix-profile/bin")))
  (when (file-directory-p nix-bin)
    (add-to-list 'exec-path nix-bin)
    (unless (member nix-bin (parse-colon-path (or (getenv "PATH") "")))
      (setenv "PATH" (concat nix-bin path-separator (or (getenv "PATH") ""))))))

;; MacOS
(when (eq system-type 'darwin)
  (set-face-attribute 'default nil :height 160))

;; Linux (GNOME): hide the title bar.  Quit with C-x C-c; move windows with Super+drag.
(when (eq system-type 'gnu/linux)
  (add-to-list 'default-frame-alist '(undecorated . t))
  (add-to-list 'initial-frame-alist '(undecorated . t)))

;; Clipboard integration (macOS TTY / WSL TTY)
;; GUI frames already sync the kill ring through `interprogram-cut-function'.
(defun my/send-to-clipboard (text)
  "Send TEXT to the OS clipboard from a TTY frame using the appropriate backend."
  (cond
   ;; macOS (TTY only)
   ((and (eq system-type 'darwin)
         (not (display-graphic-p)))
    (with-temp-buffer
      (insert text)
      (call-process-region (point-min) (point-max)
                           "pbcopy" nil nil nil)))
   ;; WSL (TUI only)
   ((and (not (display-graphic-p))
         (executable-find "clip.exe"))
    (let* ((lf-text (replace-regexp-in-string "\r\n" "\n" text))
           (utf16-text (encode-coding-string lf-text 'utf-16-le)))
      (with-temp-buffer
        (set-buffer-multibyte nil)
        (insert utf16-text)
        (call-process-region (point-min) (point-max)
                             "clip.exe" nil nil nil))))))

;; Always sync kill-ring → OS clipboard
(advice-add 'kill-new :after (lambda (text &rest _args) (my/send-to-clipboard text)))

;; Tab
(tab-bar-mode)                          ; per project, workspace

;; Treesit
(use-package treesit
  :ensure nil
  :custom
  (treesit-font-lock-level 4)
  ;; Remap the legacy major modes to their tree-sitter variants.
  (treesit-enabled-modes
   '(bash-ts-mode
     css-ts-mode
     dockerfile-ts-mode
     go-mod-ts-mode
     go-ts-mode
     json-ts-mode
     python-ts-mode
     rust-ts-mode
     toml-ts-mode
     tsx-ts-mode
     typescript-ts-mode
     yaml-ts-mode)))

;; Mode
;; markdown-ts-mode is built in but has no legacy mode to remap from.
(use-package markdown-ts-mode
  :ensure nil
  :mode
  ("\\.md\\'" . markdown-ts-mode)
  :bind
  (:map markdown-ts-mode-map
        ("C-c m p" . my/markdown-preview)
        ("C-c m b" . my/markdown-preview-browser))
  :preface
  (defconst my/markdown-preview-reload-script
    "<script>
addEventListener('load', () => {
  const y = sessionStorage.getItem('md-preview-y');
  if (y) scrollTo(0, +y);
});
setInterval(() => {
  sessionStorage.setItem('md-preview-y', scrollY);
  location.reload();
}, 2000);
</script>\n"
    "Header snippet that reloads the page every 2 seconds, keeping scroll.")

  (defun my/markdown-preview-browser-render ()
    "Render the current buffer to a standalone HTML file and return its path."
    (unless (executable-find "pandoc")
      (user-error "pandoc not found in PATH"))
    (let* ((dir (if buffer-file-name
                    (file-name-directory buffer-file-name)
                  default-directory))
           (key (md5 (or buffer-file-name (buffer-name))))
           (out (expand-file-name (format "markdown-preview-%s.html" key)
                                  temporary-file-directory))
           (header (expand-file-name (format "markdown-preview-%s-head.html" key)
                                     temporary-file-directory))
           (log (generate-new-buffer " *markdown-preview-log*")))
      (with-temp-file header
        (insert (format "<base href=\"%s\">\n" (browse-url-file-url dir))
                my/markdown-preview-reload-script))
      (unwind-protect
          (save-restriction
            (widen)
            (unless (zerop (call-process-region
                            (point-min) (point-max) "pandoc-github" nil log nil
                            "--metadata" (format "pagetitle=%s" (buffer-name))
                            "-H" header "-o" out))
              (error "pandoc failed: %s" (with-current-buffer log (buffer-string)))))
        (kill-buffer log))
      out))

  (defun my/markdown-preview-browser-after-save ()
    (my/markdown-preview-browser-render))

  (defun my/markdown-preview-browser ()
    "Open a pandoc-rendered preview in the browser and refresh it on every save."
    (interactive)
    (browse-url-of-file (my/markdown-preview-browser-render))
    (add-hook 'after-save-hook #'my/markdown-preview-browser-after-save nil t))
  (defconst my/markdown-preview-buffer "*markdown-preview*")

  (defun my/markdown-preview-render (source)
    "Render SOURCE buffer with pandoc into the preview buffer."
    (unless (executable-find "pandoc")
      (user-error "pandoc not found in PATH"))
    (let ((html (generate-new-buffer " *markdown-preview-html*"))
          (preview (get-buffer-create my/markdown-preview-buffer)))
      (unwind-protect
          (progn
            (with-current-buffer source
              (save-restriction
                (widen)
                (unless (zerop (call-process-region
                                (point-min) (point-max) "pandoc"
                                nil html nil "-f" "gfm" "-t" "html"))
                  (error "pandoc failed: %s"
                         (with-current-buffer html (buffer-string))))))
            (with-current-buffer preview
              (let ((inhibit-read-only t)
                    (line (line-number-at-pos)))
                (special-mode)
                (erase-buffer)
                (insert-buffer-substring html)
                (shr-render-region (point-min) (point-max))
                (goto-char (point-min))
                (forward-line (1- line)))))
        (kill-buffer html))
      preview))

  (defun my/markdown-preview-after-save ()
    "Refresh the preview after saving, or stop when it has been closed."
    (if (get-buffer my/markdown-preview-buffer)
        (my/markdown-preview-render (current-buffer))
      (remove-hook 'after-save-hook #'my/markdown-preview-after-save t)))

  (defun my/markdown-preview ()
    "Show a pandoc-rendered preview and refresh it on every save."
    (interactive)
    (display-buffer (my/markdown-preview-render (current-buffer))
                    '(display-buffer-reuse-window display-buffer-in-side-window
                      (side . right) (window-width . 0.5)))
    (add-hook 'after-save-hook #'my/markdown-preview-after-save nil t)))

(use-package python-ts-mode
  :ensure nil
  :functions (eglot-managed-p eglot-format-buffer eglot-format eglot-code-actions)
  :preface
  (defun my/python-eglot-before-save ()
    (when (and (eq major-mode 'python-ts-mode)
               (eglot-managed-p))
      (cond
       ((fboundp 'eglot-format-buffer)
        (eglot-format-buffer))
       ((fboundp 'eglot-format)
        (eglot-format)))
      (when (fboundp 'eglot-code-actions)
        (eglot-code-actions nil nil "source.organizeImports"))))
  (defun my/python-mode-setup ()
    (add-hook 'before-save-hook #'my/python-eglot-before-save nil t))
  :hook
  (python-ts-mode . my/python-mode-setup))

;; "go.mod" would otherwise match m2-mode's "\\.mod\\'" pattern.
(use-package go-mod-ts-mode
  :ensure nil
  :mode
  ("go\\.mod\\'" . go-mod-ts-mode))

(use-package nix-ts-mode
  :mode
  ("\\.nix\\'" . nix-ts-mode))

(use-package web-mode
  :mode
  ("\\.vue\\'" . web-mode)
  ("\\.astro\\'" . web-mode)
  :config
  (setq web-mode-markup-indent-offset 2)
  (setq web-mode-css-indent-offset 2)
  (setq web-mode-code-indent-offset 2)
  (setq web-mode-script-padding 0)
  (setq web-mode-style-padding 0)
  (setq web-mode-block-padding 0))

;; Tool
(use-package vterm
  :custom
  (vterm-max-scrollback 10000)
  :config
  ;; On Linux, vterm cannot show Mozc's preedit, so compose Japanese text
  ;; in the minibuffer and send it to the terminal. (macOS uses the OS IME.)
  (when (eq system-type 'gnu/linux)
    (defvar my/vterm-input-map
      (let ((map (make-sparse-keymap)))
        (set-keymap-parent map minibuffer-local-map)
        (define-key map (kbd "C-j") #'newline)
        map)
      "Minibuffer keymap for `my/vterm-send-japanese'. C-j inserts a newline.")

    (defun my/vterm-send-japanese ()
      "Read text with Mozc in the minibuffer and send it to vterm.
RET sends, C-j inserts a newline. Text is sent as a bracketed paste."
      (interactive)
      (let ((str (minibuffer-with-setup-hook
                     (lambda () (set-input-method "japanese-mozc"))
                   (read-from-minibuffer "Send: " nil my/vterm-input-map))))
        (vterm-send-string str t)))

    (define-key vterm-mode-map (kbd "C-c j") #'my/vterm-send-japanese))

  ;; TUIs such as kiro-cli hide the terminal cursor, which makes vterm set
  ;; `cursor-type' to nil. Show point in copy mode anyway.
  (add-hook 'vterm-copy-mode-hook
            (lambda ()
              (display-line-numbers-mode -1)
              (if vterm-copy-mode
                  (progn (setq-local cursor-type 'box)
                         (hl-line-mode 1))
                (hl-line-mode -1))))
  (advice-add 'vterm--redraw :after
              (lambda (&rest _)
                (when vterm-copy-mode
                  (setq-local cursor-type 'box)))))

(use-package envrc
  :commands (envrc-mode)
  :config
  (dolist (command '(vterm compile dape))
    (advice-add command :around #'envrc-propagate-environment)))

(use-package dape
  :commands (dape))

(defvar my/agent-shell-side-action
  '((display-buffer-in-side-window)
    (side . right)
    (slot . 0)
    (window-width . 0.45)
    (window-parameters . ((no-delete-other-windows . t))))
  "Display action that puts agent-shell buffers in the right side window.")

(defun my/agent-shell-buffer-p (buffer-or-name &optional _action)
  "Return non-nil if BUFFER-OR-NAME is an agent-shell buffer."
  (when-let ((buf (get-buffer buffer-or-name)))
    (with-current-buffer buf (derived-mode-p 'agent-shell-mode))))

(defun my/agent-shell-toggle-sidebar ()
  "Toggle the agent-shell right side window, starting a shell if none exists."
  (interactive)
  (require 'agent-shell)
  (if-let ((win (seq-find (lambda (w) (my/agent-shell-buffer-p (window-buffer w)))
                          (window-list))))
      (delete-window win)
    (if-let ((buf (car (agent-shell-buffers))))
        (select-window (display-buffer buf my/agent-shell-side-action))
      (agent-shell))))

(use-package agent-shell
  :bind (("C-c a" . my/agent-shell-toggle-sidebar)
         ("C-c A" . agent-shell-new-shell))
  :custom
  (agent-shell-session-strategy 'prompt)
  (agent-shell-display-action my/agent-shell-side-action)
  :config
  ;; The launchd-managed Emacs daemon doesn't see home.sessionVariables,
  ;; so point claude-agent-acp at the local Claude Code here.
  (setenv "CLAUDE_CODE_EXECUTABLE" (expand-file-name "~/.local/bin/claude"))

  ;; Show every agent-shell buffer in one right-hand side window,
  ;; with a tab line to switch between sessions.
  (add-to-list 'display-buffer-alist
               (cons #'my/agent-shell-buffer-p my/agent-shell-side-action))

  (defun my/agent-shell-tabs ()
    "Return the list of agent-shell buffers for the tab line."
    (seq-filter (lambda (b)
                  (with-current-buffer b (derived-mode-p 'agent-shell-mode)))
                (buffer-list)))

  (defun my/agent-shell-tab-name (buffer &optional _buffers)
    "Return a short tab label for BUFFER."
    (concat " "
            (truncate-string-to-width
             (replace-regexp-in-string "\\`\\*\\|\\*\\'" "" (buffer-name buffer))
             24 nil nil "…")
            " "))

  (defun my/agent-shell-tab-line-setup ()
    (setq-local tab-line-tabs-function #'my/agent-shell-tabs
                tab-line-tab-name-function #'my/agent-shell-tab-name
                tab-line-new-button-show nil
                tab-line-close-button-show nil
                tab-line-separator ""
                tab-line-left-button nil
                tab-line-right-button nil)
    (tab-line-mode 1))
  (add-hook 'agent-shell-mode-hook #'my/agent-shell-tab-line-setup))

(defun my/tab-line-apply-modus-faces (&rest _)
  "Style `tab-line' like a VSCode tab strip using the current Modus palette."
  (when (and (require 'modus-themes nil t)
             (facep 'tab-line-tab-current))
    (let ((get #'modus-themes-get-color-value))
      (let* ((bar    (funcall get 'bg-tab-bar))
             (active (funcall get 'bg-main))
             (other  (funcall get 'bg-tab-other))
             (fg     (funcall get 'fg-main))
             (dim    (funcall get 'fg-dim))
             (accent (funcall get 'blue-warmer))
             (gap    `(:line-width (2 . 4) :color ,bar)))
        (set-face-attribute 'tab-line nil
                            :background bar :foreground dim
                            :box nil :underline nil :overline nil)
        (set-face-attribute 'tab-line-tab nil :inherit 'tab-line :box gap)
        (set-face-attribute 'tab-line-tab-inactive nil
                            :inherit 'tab-line-tab
                            :background other :foreground dim
                            :weight 'normal :overline nil)
        (set-face-attribute 'tab-line-tab-current nil
                            :inherit 'tab-line-tab
                            :background active :foreground fg
                            :weight 'semibold :overline accent)
        (set-face-attribute 'tab-line-highlight nil
                            :inherit 'tab-line-tab-inactive
                            :background active :foreground fg
                            :box gap)))))

(with-eval-after-load 'tab-line
  (my/tab-line-apply-modus-faces)
  (add-hook 'modus-themes-after-load-theme-hook #'my/tab-line-apply-modus-faces))

;; WSL has no logind session that polkit allows to inhibit sleep, so
;; `system-sleep-block-sleep' fails with a dbus warning.
;; Detect WSL from the kernel release: a systemd-started daemon does not
;; inherit WSL_DISTRO_NAME.
(when (string-match-p "microsoft\\|WSL" operating-system-release)
  (with-eval-after-load 'system-sleep
    (advice-add 'system-sleep-block-sleep :override #'ignore)))

(use-package consult
  :bind
  (("C-x b" . consult-buffer)
   ("C-s"   . consult-line)
   ("C-x C-r" . consult-recent-file))
  :commands (consult-line consult-buffer))

(use-package orderless
  :custom
  (completion-styles '(orderless basic))
  (completion-category-overrides
   '((file (styles basic partial-completion))))
  :config
  (setq orderless-matching-styles
        '(orderless-literal
          orderless-prefixes
          orderless-regexp)))

(use-package vertico
  :after (orderless)
  :init
  (vertico-mode)
  :custom
  (vertico-cycle t)
  (vertico-sort-function #'vertico-sort-directories-first))

(use-package marginalia
  :after (vertico)
  :init
  (marginalia-mode)
  :config
  (setq marginalia-align 'right))

(use-package which-key
  :init
  (which-key-mode)
  :custom
  (which-key-idle-delay 1.0))

(use-package magit
  :commands (magit-status magit-blame))

;; Personal libraries live in lisp/ next to the real init.el
;; (~/.emacs.d/init.el is a symlink into the dotfiles repo).
(add-to-list 'load-path
             (expand-file-name "lisp"
                               (file-name-directory (file-truename user-init-file))))

;; C-c C-g in the commit buffer: AI-generated commit message.
(with-eval-after-load 'git-commit
  (autoload 'my/commit-message-generate "my-commit-message" nil t)
  (define-key git-commit-mode-map (kbd "C-c C-g") #'my/commit-message-generate))

(use-package yasnippet
  :config
  (yas-global-mode 1))

(use-package cfn-mode
  :preface
  (defvar-local my/cfn-lint--proc nil)
  (defun my/cfn-lint-flymake (report-fn &rest _args)
    (unless (executable-find "cfn-lint")
      (error "Cannot find cfn-lint"))
    (when (process-live-p my/cfn-lint--proc)
      (kill-process my/cfn-lint--proc))
    (let* ((source (current-buffer))
           (extension (file-name-extension (or (buffer-file-name source) "")))
           (temp-file (make-temp-file "flymake-cfn-" nil
                                      (and extension (concat "." extension)))))
      (save-restriction
        (widen)
        (write-region nil nil temp-file nil 0))
      (setq my/cfn-lint--proc
            (make-process
             :name "cfn-lint-flymake"
             :noquery t
             :connection-type 'pipe
             :buffer (generate-new-buffer " *cfn-lint-flymake*")
             :command (list "cfn-lint" "-f" "parseable" temp-file)
             :sentinel
             (lambda (proc _event)
               (when (memq (process-status proc) '(exit signal))
                 (unwind-protect
                     (if (with-current-buffer source (eq proc my/cfn-lint--proc))
                         (with-current-buffer (process-buffer proc)
                           (goto-char (point-min))
                           (let (diags)
                             (while (re-search-forward
                                     "^\\([^:]+\\):\\([0-9]+\\):\\([0-9]+\\):\\([^:]+\\):\\([^:]+\\):\\(.*\\)$"
                                     nil t)
                               (let* ((lnum (string-to-number (match-string 2)))
                                      (col (string-to-number (match-string 3)))
                                      (level (match-string 4))
                                      (msg (match-string 6))
                                      (pos (flymake-diag-region source lnum col))
                                      (type (pcase level
                                              ("warning" :warning)
                                              ("info" :note)
                                              (_ :error))))
                                 (push (flymake-make-diagnostic
                                        source (car pos) (cdr pos) type msg)
                                       diags)))
                             (funcall report-fn diags)))
                       (flymake-log :warning "Canceling obsolete check %s" proc))
                   (when (buffer-live-p (process-buffer proc))
                     (kill-buffer (process-buffer proc)))
                   (when (file-exists-p temp-file)
                     (delete-file temp-file)))))))))
  (defun my-cfn-mode-setup ()
    (add-hook 'flymake-diagnostic-functions #'my/cfn-lint-flymake nil t)
    (eglot-ensure))
  :hook
  (cfn-mode . my-cfn-mode-setup))

(use-package dired-subtree
  :bind (:map dired-mode-map
              ("i" . dired-subtree-insert)
              (";" . dired-subtree-remove)
              ("<tab>" . 'dired-subtree-toggle)))

(use-package dired-sidebar
  :bind (("C-x C-n" . dired-sidebar-toggle-sidebar))
  :commands (dired-sidebar-toggle-sidebar)
  :hook
  (dired-sidebar-mode . auto-revert-mode)
  :custom
  (dired-sidebar-use-term-integration t)
  (dired-sidebar-theme 'nerd-icons))

(use-package corfu
  :init
  (global-corfu-mode)
  (corfu-popupinfo-mode)
  :custom
  (corfu-auto t)
  (corfu-auto-delay 0.2)
  (corfu-auto-prefix 2)
  (corfu-popupinfo-delay '(0.5 . 0.2))
  (corfu-cycle t)
  (corfu-preselect 'prompt)
  (corfu-quit-no-match 'separator))

(use-package corfu-terminal
  :if (and (< emacs-major-version 31) (not (display-graphic-p)))
  :init (corfu-terminal-mode))

(use-package cape
  :bind ("C-c p" . cape-prefix-map)
  :init
  (add-to-list 'completion-at-point-functions #'cape-dabbrev)
  (add-to-list 'completion-at-point-functions #'cape-file))

(use-package embark
  :commands (embark-act embark-dwim embark-bindings)
  :bind
  (("C-c e" . embark-act)
   ("C-c d" . embark-dwim)
   ("C-h B" . embark-bindings))
  :init
  (setq prefix-help-command #'embark-prefix-help-command))

(use-package embark-consult
  :after (embark consult)
  :hook
  (embark-collect-mode . consult-preview-at-point-mode))

;; gcmh manages gc-cons-threshold (high while active, low when idle).
(use-package gcmh
  :init (gcmh-mode 1))

;; Persist minibuffer history, recent files and cursor positions.
(use-package savehist
  :ensure nil
  :init (savehist-mode 1))

(use-package recentf
  :ensure nil
  :init (recentf-mode 1)
  :custom
  (recentf-max-saved-items 200))

(use-package saveplace
  :ensure nil
  :init (save-place-mode 1))

;; Reload buffers (and dired listings) changed on disk, e.g. by agents.
(use-package autorevert
  :ensure nil
  :init (global-auto-revert-mode 1)
  :custom
  (global-auto-revert-non-file-buffers t)
  (auto-revert-verbose nil))

;; Lsp
(use-package eglot
  :demand t
  :preface
  (defconst my/eglot-yaml-custom-tags
    ["!And"
     "!If"
     "!Not"
     "!Equals"
     "!Or"
     "!FindInMap"
     "!Base64"
     "!Cidr"
     "!Ref"
     "!Sub"
     "!GetAtt"
     "!GetAZs"
     "!ImportValue"
     "!Select"
     "!Split"
     "!Join"
     "!And sequence"
     "!If sequence"
     "!Not sequence"
     "!Equals sequence"
     "!Or sequence"
     "!FindInMap sequence"
     "!Join sequence"
     "!Sub sequence"
     "!ImportValue sequence"
     "!Select sequence"
     "!Split sequence"])
  (defconst my/eglot-workspace-configuration
    `((:yaml . (:customTags ,my/eglot-yaml-custom-tags))
      (:ty . (:diagnosticMode "workspace"))
      (:ruff . (:configuration ,(expand-file-name "~/dotfiles/ruff.toml")
                :configurationPreference "filesystemFirst"
                :format (:preview t)))
      (:eslint . (:format (:enable t)))))
  (defun my/eglot-project-root ()
    (or (when-let ((project (project-current nil)))
          (project-root project))
        (locate-dominating-file default-directory ".git")
        default-directory))
  (defun my/eglot-node-bin (bin)
    (let* ((root (my/eglot-project-root))
           (is-remote (file-remote-p root))
           ;; Strip TRAMP prefix if present (e.g., /ssh:root@localhost#2222:/app)
           (root (if is-remote (file-local-name root) root))
           (local (and root (expand-file-name (concat "node_modules/.bin/" bin) root))))
      ;; For remote connections, always return the full path (will be verified in container)
      ;; For local connections, check if executable locally first
      (if is-remote
          local
        (if (and local (file-executable-p local)) local bin))))
  (defun my/eglot-rass (&rest servers)
    (cons "rass"
          (apply #'append
                 (mapcar (lambda (server)
                           (append '("--") server))
                         servers))))
  (defun my/eglot-typescript-server ()
    (let* ((root (my/eglot-project-root))
           ;; Strip TRAMP prefix if present
           (root (if (file-remote-p root) (file-local-name root) root))
           (tsserver (and root (expand-file-name "node_modules/typescript/lib/tsserver.js" root)))
           (cmd (list (my/eglot-node-bin "typescript-language-server") "--stdio")))
      (if (and tsserver (file-exists-p tsserver))
          (append cmd (list "--tsserver-path" tsserver))
        cmd)))
  (defun my/eglot-eslint-server ()
    (list (my/eglot-node-bin "vscode-eslint-language-server") "--stdio"))
  (defun my/eglot-vue-server ()
    (list (my/eglot-node-bin "vue-language-server") "--stdio"))
  (defun my/eglot-astro-server ()
    (list (my/eglot-node-bin "astro-ls") "--stdio"))
  (defun my/eglot-yaml-server (&rest _args)
    (list (my/eglot-node-bin "yaml-language-server") "--stdio"))
  (defun my/eglot-json-server (&rest _args)
    (list (my/eglot-node-bin "vscode-json-language-server") "--stdio"))
  (defun my/eglot-css-server (&rest _args)
    (list (my/eglot-node-bin "vscode-css-language-server") "--stdio"))
  (defun my/eglot-dockerfile-server (&rest _args)
    (list (my/eglot-node-bin "docker-langserver") "--stdio"))
  (defun my/eglot-bash-server (&rest _args)
    (list (my/eglot-node-bin "bash-language-server") "start"))
  (defun my/eglot-toml-server (&rest _args)
    (list "taplo" "lsp" "stdio"))
  (defun my/eglot-marksman-server (&rest _args)
    (list "marksman" "server"))
  (defun my/eglot-texlab-server (&rest _args)
    (list "texlab"))
  (defun my/eglot-rust-server (&rest _args)
    (list "rust-analyzer"))
  (defun my/eglot-fortran-server (&rest _args)
    (list "fortls" "--lowercase_intrinsics"))
  (defun my/eglot-ruff-server ()
    (list "ruff" "server"))
  (defun my/eglot-ty-server ()
    (list "ty" "server"))
  (defun my/eglot-python-server (&rest _args)
    (my/eglot-rass
     (my/eglot-ty-server)
     (my/eglot-ruff-server)))
  (defun my/eglot-typescript-rass (&rest _args)
    (my/eglot-rass
     (my/eglot-typescript-server)
     (my/eglot-eslint-server)))
  (defun my/eglot-web-mode-server (&rest _args)
    (let ((ext (file-name-extension (or buffer-file-name ""))))
      (cond
       ((equal ext "vue")
        (my/eglot-rass
         (my/eglot-vue-server)
         (my/eglot-typescript-server)
         (my/eglot-eslint-server)))
       (t (my/eglot-typescript-rass)))))
  :init
  (setq eglot-workspace-configuration my/eglot-workspace-configuration)
  :hook
  ((f90-mode . eglot-ensure)
   (rust-ts-mode . eglot-ensure)
   (tex-mode . eglot-ensure)
   (python-ts-mode . eglot-ensure)
   (web-mode . eglot-ensure)
   (yaml-ts-mode . eglot-ensure)
   (bash-ts-mode . eglot-ensure)
   (toml-ts-mode . eglot-ensure)
   (dockerfile-ts-mode . eglot-ensure)
   (typescript-ts-mode . eglot-ensure)
   (tsx-ts-mode . eglot-ensure)
   (markdown-ts-mode . eglot-ensure)
   (json-ts-mode . eglot-ensure)
   (css-ts-mode . eglot-ensure))
  :custom
  (eglot-code-action-indicator "A")
  :config
  (dolist (entry
           '((python-ts-mode . my/eglot-python-server)
             ((typescript-ts-mode tsx-ts-mode) . my/eglot-typescript-rass)
             (web-mode . my/eglot-web-mode-server)
             ((yaml-ts-mode cfn-mode) . my/eglot-yaml-server)
             (bash-ts-mode . my/eglot-bash-server)
             (toml-ts-mode . my/eglot-toml-server)
             (dockerfile-ts-mode . my/eglot-dockerfile-server)
             (markdown-ts-mode . my/eglot-marksman-server)
             (json-ts-mode . my/eglot-json-server)
             (css-ts-mode . my/eglot-css-server)
             (tex-mode . my/eglot-texlab-server)
             (rust-ts-mode . my/eglot-rust-server)
             (f90-mode . my/eglot-fortran-server)))
    (add-to-list 'eglot-server-programs entry)))

;; Org
(use-package org
  :custom
  (org-highlight-latex-and-related '(latex script entities))
  :config
  ;; Active Babel languages
  (org-babel-do-load-languages
   'org-babel-load-languages
   '((python . t)
     (emacs-lisp . t))))

(use-package org-modern
  :hook
  (org-mode . org-modern-mode)
  (org-agenda-finalize . org-modern-agenda))

;; Formatter
(use-package sqlformat
  :custom
  (sqlformat-command 'sql-formatter))

;; Mozc
(use-package mozc
  :ensure nil
  :if (eq system-type 'gnu/linux)
  :config
  ;; mozc_emacs_helper comes from nixpkgs' mozc (see flake.nix).
  (setq default-input-method "japanese-mozc")
  ;; Keep this Mozc separate from the system one (e.g. Fedora's ibus-mozc,
  ;; which may be a different version). Both would otherwise share
  ;; ~/.config/mozc and its IPC socket, and the helper gets no response.
  ;; Only the helper process (and the mozc_server it starts) sees the
  ;; changed XDG_CONFIG_HOME; other Emacs subprocesses are unaffected.
  (defvar my/mozc-config-home
    (expand-file-name "emacs-mozc-config" (or (getenv "XDG_DATA_HOME")
                                              "~/.local/share")))
  (define-advice mozc-helper-process-start
      (:around (orig-fun &rest args) my/isolate-mozc-config)
    (make-directory (expand-file-name "mozc" my/mozc-config-home) t)
    (let ((process-environment
           (cons (concat "XDG_CONFIG_HOME=" my/mozc-config-home)
                 process-environment)))
      (apply orig-fun args))))

;; On pgtk builds, do not use GtkIMContext (ibus). Emacs's own Mozc
;; (C-\) is the only input method inside Emacs, which avoids double
;; conversion with the system ibus-mozc.
(when (boundp 'pgtk-use-im-context-on-new-connection)
  (setq pgtk-use-im-context-on-new-connection nil))

(custom-set-variables
 ;; custom-set-variables was added by Custom.
 ;; If you edit it by hand, you could mess it up, so be careful.
 ;; Your init file should contain only one such instance.
 ;; If there is more than one, they won't work right.
 '(auth-source-save-behavior nil)
 '(custom-enabled-themes '(modus-operandi-tinted))
 '(frame-inhibit-implied-resize t)
 '(indent-tabs-mode nil)
 '(inhibit-startup-screen t)
 '(make-backup-files nil)
 '(menu-bar-mode nil)
 '(org-agenda-files nil)
 '(refactor-indicator "A" nil nil "Customized with use-package eglot")
 '(require-final-newline t)
 '(scroll-bar-mode nil)
 '(show-trailing-whitespace t)
 '(tool-bar-mode nil))
(custom-set-faces
 ;; custom-set-faces was added by Custom.
 ;; If you edit it by hand, you could mess it up, so be careful.
 ;; Your init file should contain only one such instance.
 ;; If there is more than one, they won't work right.
 )

(when (file-exists-p my/local-variable-permissions-file)
  (load my/local-variable-permissions-file nil t t))

(provide 'init)
;;; init.el ends here
