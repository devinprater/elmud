#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

elmud_src="$script_dir/elmud.el"
emacspeak_elmud_src="$script_dir/emacspeak-elmud.el"

if [[ ! -f "$elmud_src" || ! -f "$emacspeak_elmud_src" ]]; then
  echo "Error: elmud.el or emacspeak-elmud.el not found in $script_dir" >&2
  exit 1
fi

pick_first_existing() {
  for dir in "$@"; do
    if [[ -n "$dir" && -d "$dir" ]]; then
      printf '%s\n' "$dir"
      return 0
    fi
  done
  return 1
}

default_lisp_dir="$(pick_first_existing \
  "$HOME/.emacs.d/lisp" \
  "$HOME/.config/emacs/lisp" \
  "$HOME/.emacs.d/site-lisp" \
  "$HOME/.config/emacs/site-lisp" \
  "$HOME/Library/Application Support/Emacs/lisp" \
  "$HOME/Library/Preferences/Aquamacs Emacs/lisp" \
  || true)"

if [[ -z "${default_lisp_dir}" ]]; then
  if [[ -d "$HOME/.config/emacs" ]]; then
    default_lisp_dir="$HOME/.config/emacs/lisp"
  else
    default_lisp_dir="$HOME/.emacs.d/lisp"
  fi
fi

install_dir="${ELMUD_INSTALL_DIR:-${default_lisp_dir}/elmud}"
mkdir -p "$install_dir"

cp -f "$elmud_src" "$install_dir/elmud.el"
cp -f "$emacspeak_elmud_src" "$install_dir/emacspeak-elmud.el"

find_emacspeak_dir() {
  local candidates=()
  if [[ -n "${EMACSPEAK_DIR:-}" ]]; then
    candidates+=("$EMACSPEAK_DIR")
  fi
  if [[ -n "${EMACSPEAK_DIRECTORY:-}" ]]; then
    candidates+=("$EMACSPEAK_DIRECTORY")
  fi
  if [[ -n "${EMACSPEAK:-}" ]]; then
    candidates+=("$EMACSPEAK")
  fi
  candidates+=(
    "${default_lisp_dir}/emacspeak"
    "${default_lisp_dir}/../emacspeak"
    "$HOME/emacspeak"
  )
  pick_first_existing "${candidates[@]}" || true
}

emacspeak_dir="$(find_emacspeak_dir)"

init_file="${ELMUD_INIT:-}"
if [[ -z "$init_file" ]]; then
  init_file="$(pick_first_existing \
    "$HOME/.emacs.d/init.el" \
    "$HOME/.config/emacs/init.el" \
    "$HOME/.emacs" \
    "$HOME/.emacs.el" \
    || true)"
fi

if [[ -z "$init_file" ]]; then
  init_file="$HOME/.emacs.d/init.el"
  mkdir -p "$(dirname "$init_file")"
  touch "$init_file"
fi

marker=";; Begin ElMUD setup"
if grep -Fq "$marker" "$init_file"; then
  echo "ElMUD setup block already present in $init_file"
else
  elisp_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/\"/\\"/g'
  }

  install_dir_esc="$(elisp_escape "$install_dir")"
  emacspeak_dir_esc="$(elisp_escape "$emacspeak_dir")"

  {
    echo ""
    echo ";; Begin ElMUD setup"
    echo "(let ((elmud-dir \"${install_dir_esc}\"))"
    echo "  (add-to-list 'load-path elmud-dir))"
    if [[ -n "$emacspeak_dir" ]]; then
      echo "(let ((emacspeak-dir \"${emacspeak_dir_esc}\"))"
      echo "  (when (and (stringp emacspeak-dir)"
      echo "             (file-directory-p emacspeak-dir)"
      echo "             (or (not (boundp 'emacspeak-directory))"
      echo "                 (not (stringp emacspeak-directory))))"
      echo "    (setq emacspeak-directory emacspeak-dir)"
      echo "    (add-to-list 'load-path (expand-file-name \"lisp\" emacspeak-directory))))"
    fi
    echo "(require 'elmud)"
    echo "(require 'emacspeak-elmud)"
    echo ";; End ElMUD setup"
  } >> "$init_file"
  echo "Added ElMUD setup block to $init_file"
fi

echo "ElMUD installed to: $install_dir"
if [[ -n "$emacspeak_dir" ]]; then
  echo "Emacspeak detected at: $emacspeak_dir"
else
  echo "Emacspeak not detected. Ensure it is on your load-path."
fi
