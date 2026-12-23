;;; my-project-test.el --- ERT tests for my-project -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)

(add-to-list 'load-path
             (expand-file-name
              "../lisp" (file-name-directory (or load-file-name buffer-file-name))))
(require 'my-project)

(ert-deftest my/project-setup-applies-buffer-settings ()
  (with-temp-buffer
    (cl-letf (((symbol-function 'envrc-mode) #'ignore))
      (my/project-setup))
    (should my/project-workspace)
    (should-not indent-tabs-mode)
    (should (memq #'my/project-format-on-save before-save-hook))
    (should (assq 'project-debugpy dape-configs))
    (should-not (assq 'project-debugpy (default-value 'dape-configs)))))

(ert-deftest my/project-format-on-save-ignores-other-buffers ()
  (with-temp-buffer
    (setq buffer-file-name "/nonexistent/sample.py")
    (insert "x=1\n")
    (my/project-format-on-save)
    (should (equal (buffer-string) "x=1\n"))
    (set-buffer-modified-p nil)))

(ert-deftest my/project-format-on-save-replaces-text-and-keeps-point ()
  (with-temp-buffer
    (setq buffer-file-name "/nonexistent/sample.json")
    (insert "aaa\nbbb\nccc\n")
    (goto-char (point-min))
    (search-forward "cc")
    (setq-local my/project-workspace t)
    (cl-letf (((symbol-function 'my/project-run-filter)
               (lambda (&rest _)
                 (goto-char (point-min))
                 (search-forward "bbb")
                 (replace-match "BBBBB"))))
      (my/project-format-on-save))
    (should (equal (buffer-string) "aaa\nBBBBB\nccc\n"))
    (should (looking-back "cc" (line-beginning-position)))
    (set-buffer-modified-p nil)))

;;; my-project-test.el ends here
