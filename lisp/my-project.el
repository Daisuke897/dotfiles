;;; my-project.el --- Shared project settings -*- lexical-binding: t; -*-
;;; Commentary:
;; Enable these settings from a project's .dir-locals.el:
;;   ((nil . ((eval . (progn (require 'my-project) (my/project-setup))))))
;;; Code:

(require 'subr-x)

(declare-function envrc-mode "envrc")
(declare-function my/python-eglot-before-save "init")
(defvar dape-configs)

(defvar-local my/project-workspace nil)

(defun my/project-run-filter (program &rest args)
  "Filter the accessible buffer text through PROGRAM with ARGS.
Send the text to standard input and replace it with standard output.
Signal an error if PROGRAM is unavailable or exits unsuccessfully,
including its standard error output in the error message.
Use a scratch buffer when the original text must survive a failure."
  (unless (executable-find program)
    (error "Required formatter not found: %s" program))
  (let ((stderr-file (make-temp-file "project-formatter-error-")))
    (unwind-protect
        (let ((status (apply #'call-process-region
                             (point-min) (point-max) program t
                             (list t stderr-file) nil args)))
          (unless (and (integerp status) (zerop status))
            (error "%s failed (%s): %s" program status
                   (with-temp-buffer
                     (insert-file-contents stderr-file)
                     (string-trim (buffer-string))))))
      (delete-file stderr-file))))

(defun my/project-oxlint-fix (filename)
  "Apply Oxlint safe fixes to the accessible buffer text for FILENAME.
Use a temporary file beside FILENAME with the same extension so Oxlint
can discover nearby configuration and select the appropriate parser.
Replace the buffer text with the fixed file and report the number of
remaining diagnostics.  Do not modify FILENAME itself.
Signal an error if Oxlint is unavailable or does not process one file
successfully.  Always remove temporary files and the output buffer."
  (unless (executable-find "oxlint")
    (error "Required formatter not found: oxlint"))
  (let ((temp-file (make-temp-file
                    (expand-file-name ".project-format-" (file-name-directory filename))
                    nil (concat "." (file-name-extension filename))))
        (stderr-file (make-temp-file "project-oxlint-error-")))
    (unwind-protect
        (progn
          (write-region (point-min) (point-max) temp-file nil 'silent)
          (let ((output (generate-new-buffer " *project-oxlint*")))
            (unwind-protect
                (let* ((status (process-file "oxlint" nil (list output stderr-file) nil
                                             "--fix" "--format" "json" temp-file))
                       (result (with-current-buffer output
                                 (condition-case nil
                                     (json-parse-string (buffer-string))
                                   (json-parse-error nil)))))
                  (unless (and (integerp status)
                               (memq status '(0 1))
                               (hash-table-p result)
                               (equal (gethash "number_of_files" result) 1))
                    (error "oxlint failed (%s): %s" status
                           (with-temp-buffer
                             (insert-file-contents stderr-file)
                             (string-trim (buffer-string)))))
                  (when (> (length (gethash "diagnostics" result)) 0)
                    (message "Oxlint: %d remaining diagnostic(s)"
                             (length (gethash "diagnostics" result))))
                  (erase-buffer)
                  (insert-file-contents temp-file))
              (kill-buffer output))))
      (delete-file temp-file)
      (delete-file stderr-file))))

(defun my/project-format-on-save ()
  "Format and fix the current project file before it is saved.
Run only in local file buffers with `my/project-workspace' enabled
and a supported extension.  Apply Ruff fixes then formatting for Python,
Oxfmt then Oxlint fixes for JavaScript, TypeScript and Vue, and Oxfmt
alone for CSS and SCSS.  Use Prettier, shfmt or Taplo for other supported
file types.
Process the entire buffer, even when narrowed, in a scratch buffer.
Replace the original text only after all steps succeed; otherwise signal
an error and leave the original text unchanged."
  (when (and my/project-workspace buffer-file-name (not (file-remote-p buffer-file-name)))
    (let* ((filename buffer-file-name)
           (extension (downcase (or (file-name-extension filename) "")))
           (source (current-buffer)))
      (when (member extension '("py" "pyi" "js" "jsx" "mjs" "cjs" "ts" "tsx"
                                "vue" "css" "scss" "html" "json" "jsonc" "md"
                                "yaml" "yml" "sh" "bash" "toml"))
        (save-restriction
          (widen)
          (with-temp-buffer
            (insert-buffer-substring source)
            (cond
             ((member extension '("py" "pyi"))
              (my/project-run-filter "ruff" "check" "--fix-only" "--stdin-filename" filename "-")
              (my/project-run-filter "ruff" "format" "--stdin-filename" filename "-"))
             ((member extension '("js" "jsx" "mjs" "cjs" "ts" "tsx" "vue" "css" "scss"))
              (my/project-run-filter "oxfmt" "--stdin-filepath" filename)
              (when (member extension '("js" "jsx" "mjs" "cjs" "ts" "tsx" "vue"))
                (my/project-oxlint-fix filename)))
             ((member extension '("html" "json" "jsonc" "md" "yaml" "yml"))
              (my/project-run-filter "prettier" "--stdin-filepath" filename))
             ((member extension '("sh" "bash"))
              (my/project-run-filter "shfmt" "-i" "4" "-filename" filename))
             ((equal extension "toml")
              (my/project-run-filter "taplo" "format" "--stdin-filepath" filename "-")))
            (let ((formatted (current-buffer)))
              (with-current-buffer source
                (replace-region-contents (point-min) (point-max) formatted)))))))))

(defun my/project-open-infra ()
  "Open the directory specified by INFRA_BASE in Dired.
Require the current buffer to have `my/project-workspace' enabled.
Signal a user error if the workspace is not enabled or INFRA_BASE
does not name an existing directory."
  (interactive)
  (unless my/project-workspace
    (user-error "Run this command from the project workspace"))
  (let ((infra (getenv "INFRA_BASE")))
    (unless (and infra (file-directory-p infra))
      (user-error "INFRA_BASE is not set to an existing directory"))
    (dired infra)))

(defun my/project-pytest (directory pytest)
  "Run the PYTEST executable in DIRECTORY through `compile'.
When called interactively, prompt for both the working directory and
the executable, allowing the test environment to be chosen explicitly.
Require `my/project-workspace' and locate the project root through
.dir-locals.el.  Pass -v and --no-cov, and use the root pyproject.toml
as the coverage configuration.
Reject missing directories, non-executable PYTEST paths, and directories
inside cfn/ or containing cfn/.  Stack-specific test configuration is
deliberately outside this command's scope."
  (interactive
   (list (read-directory-name "Test working directory: ")
         (read-file-name "Pytest executable: " nil (executable-find "pytest") t)))
  (let ((root (locate-dominating-file default-directory ".dir-locals.el")))
    (unless (and my/project-workspace root)
      (user-error "Run this command from the project workspace"))
    (unless (file-directory-p directory)
      (user-error "Test directory does not exist: %s" directory))
    (let ((test-directory (file-name-as-directory (file-truename directory)))
          (stacks (file-name-as-directory (file-truename (expand-file-name "cfn" root)))))
      (when (or (file-in-directory-p test-directory stacks)
                (file-in-directory-p stacks test-directory)
                (equal test-directory stacks))
        (user-error "Stack tests are not configured by my/project-pytest")))
    (unless (file-executable-p pytest)
      (user-error "Pytest is not executable: %s" pytest))
    (let ((default-directory directory))
      (compile (concat (shell-quote-argument pytest) " -v --no-cov --cov-config="
                       (shell-quote-argument (expand-file-name "pyproject.toml" root)))))))

(defun my/project-setup ()
  "Apply the shared project settings to the current buffer."
  (setq-local my/project-workspace t)
  (envrc-mode 1)
  (setq-local indent-tabs-mode nil)
  (when (member (downcase (or (file-name-extension (or buffer-file-name "")) ""))
                '("html" "css" "scss" "js" "jsx" "mjs" "cjs" "ts" "tsx"
                  "vue" "json" "jsonc" "md" "toml" "yaml" "yml"))
    (setq-local tab-width 2)
    (setq-local js-indent-level 2)
    (setq-local css-indent-offset 2)
    (setq-local typescript-ts-mode-indent-offset 2)
    (setq-local json-ts-mode-indent-offset 2)
    (setq-local nxml-child-indent 2))
  (when buffer-auto-save-file-name
    (let ((directory (expand-file-name "project-auto-save/" user-emacs-directory)))
      (make-directory directory t)
      (setq-local auto-save-file-name-transforms `((".*" ,directory sha256)))
      (auto-save-mode -1)
      (auto-save-mode 1)))
  (remove-hook 'before-save-hook #'my/python-eglot-before-save t)
  (add-hook 'before-save-hook #'my/project-format-on-save nil t)

  (require 'dape)
  (setq-local dape-configs (copy-tree (default-value 'dape-configs)))
  (setf (alist-get 'project-debugpy dape-configs)
        '(modes (python-mode python-ts-mode)
          ensure dape-ensure-command
          command "debugpy-adapter"
          command-args ("--host" "127.0.0.1" "--port" :autoport)
          port :autoport
          :request "launch"
          :type "python"
          :cwd dape-cwd
          :program dape-buffer-default
          :console "integratedTerminal"
          :justMyCode nil)))

(provide 'my-project)
;;; my-project.el ends here
