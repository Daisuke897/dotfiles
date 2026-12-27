# Dotfiles

Personal configuration files for development environment and Emacs.

## Requirements
- [Nix](https://nixos.org/) with flakes enabled
- Emacs

## Usage

Apply the Home Manager configuration to install all shared tooling:

```bash
home-manager switch --flake .#nakada0907@linux
```

On macOS (ARM):

```bash
home-manager switch --flake .#daisuke@mac
```

### Updating dependencies

`flake.lock` pins `nixpkgs`, `home-manager`, and `emacs-overlay`. Update it, then re-apply the configuration:

```bash
nix flake update                 # update all inputs
nix flake update emacs-overlay   # or update a single input
home-manager switch --flake .#daisuke@mac   # or .#nakada0907@linux
```

Commit `flake.lock` on its own so it is easy to revert. To move to a new release, change the `nixpkgs` and `home-manager` branch names in `flake.nix` first.

### Home Manager config

The Home Manager configuration now installs the same language servers, formatters, `uv`, `ruff`, and helper tools that the dev shell used to provide, plus `cfn-lint`, `rassumfrassum`, and the merged tree-sitter grammars needed by Emacs. It also exports `TREE_SITTER_GRAMMAR_PATH` and `VUE_LSP_PATH` so Emacs picks up those binaries without needing `nix develop`.

### Emacs launcher

Launch Emacs normally; project-local `.venv/bin` directories still take precedence when you start Emacs from a shell inside the project directory.

### Python Virtual Environment

This project uses [uv](https://docs.astral.sh/uv/) for Python dependency management. Synchronize the Python virtual environment with:

```bash
uv sync
```

## What's Included

- **Emacs configuration** (`init.el`, `early-init.el`)
- **Nix flake** for reproducible development environment with:
  - Language servers (TypeScript, Vue, Python, Rust, Fortran, YAML, LaTeX, Markdown)
  - Tree-sitter grammars
  - Development tools (ruff, pyright, bash-completion)
  - [claude-agent-acp](https://github.com/agentclientprotocol/claude-agent-acp) (ACP adapter for Claude, used by Emacs agent-shell; pulls in nixpkgs' unfree `claude-code`, allowed via `allowUnfreePredicate`)
- **Ruff configuration** (`ruff.toml`)
- **GitHub Copilot CLI skills** (`copilot/skills/`) - custom extensions for Copilot CLI
  - AWS role assumption and SSO login
  - Commit message generation
  - Forgejo instance operations

## GitHub Copilot CLI Skills

Custom skills for the GitHub Copilot CLI are included in `copilot/skills/`. These are symlinked to `~/.copilot/skills` for seamless integration across machines.

**Setup on new machines**:
```bash
ln -s ~/dotfiles/copilot/skills ~/.copilot/skills
```

See [`copilot/skills/README.md`](./copilot/skills/README.md) for skill details.

## LICENSE
This program is licensed under the Apache License, Version 2.0.
