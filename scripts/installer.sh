#!/bin/bash

if ! command -v yay &>/dev/null; then
  echo "Error: yay not found."
  exit 1
fi

INSTALLED_FILE=$(mktemp)

cleanup() {
  trap - INT TERM EXIT
  jobs -pr | xargs -r kill -TERM 2>/dev/null
  rm -f "$INSTALLED_FILE"
  exit 130
}

trap cleanup INT TERM
trap 'rm -f "$INSTALLED_FILE"' EXIT

pacman -Qq | sort -u > "$INSTALLED_FILE"

get_preview() {
  local mode="$1"
  shift
  local raw="$*"
  local pkg="${raw#" [✓] "}"
  pkg="${pkg#"[✓] "}"
  pkg="${pkg#"    "}"
  pkg="$(echo "$pkg" | awk '{print $NF}')"
  [[ -z "$pkg" ]] && return

  if [[ "$mode" == "pkgbuild" ]]; then
    yay -Gpa "$pkg" 2>/dev/null | tail -n +5
  else
    pacman -Qi "$pkg" 2>/dev/null ||
    pacman -Si "$pkg" 2>/dev/null ||
    yay -Si "$pkg" 2>/dev/null ||
    yay -Siia "$pkg" 2>/dev/null
  fi
}
export -f get_preview

update_system() {
  yay -Syu
  pacman -Qq | sort -u > "$INSTALLED_FILE"
}
export -f update_system

list_all() {
  {
    pacman -Slq
    yay -Slqa 2>/dev/null
  } | awk -v inst="$INSTALLED_FILE" '
    BEGIN {
      while ((getline line < inst) > 0)
        installed[line] = 1
      close(inst)
    }
    !seen[$0]++ && !($0 in installed) {
      print "    " $0
    }
  '
}
export -f list_all

list_by_size() {
  LC_ALL=C pacman -Qi | awk '
    /^Name/ {
      pkg = $3
    }
    /^Installed Size/ {
      val = $4
      unit = $5
      mult = 1

      if (unit ~ /^GiB|^GB/)
        mult = 1024 * 1024 * 1024
      else if (unit ~ /^MiB|^MB/)
        mult = 1024 * 1024
      else if (unit ~ /^KiB|^KB/)
        mult = 1024

      size_bytes = val * mult
      size_str = sprintf("%7.2f %s", val, unit)

      printf "%016.0f\t%-12s\t%s\n", size_bytes, size_str, pkg
    }
  ' | sort -rn | awk -F'\t' '{ printf "[✓] %-12s %s\n", $2, $3 }'
}
export -f list_by_size
export INSTALLED_FILE

fzf_args=(
  --multi
  --preview 'bash -c "get_preview info {}"'
  --preview-label='alt-p: toggle preview, alt-b/B: toggle PKGBUILD, alt-j/k: scroll, tab: multi-select'
  --preview-label-pos='bottom'
  --preview-window 'down:65%:wrap'
  --bind 'ctrl-c:abort'
  --bind 'alt-p:toggle-preview'
  --bind 'alt-d:preview-half-page-down,alt-u:preview-half-page-up'
  --bind 'alt-k:preview-up,alt-j:preview-down'
  --bind 'alt-b:change-preview:bash -c "get_preview pkgbuild {}"'
  --bind "ctrl-i:reload(bash -c list_by_size)+change-prompt(Installed: )"
  --bind "ctrl-a:reload(bash -c list_all)+change-prompt(Package: )"
  --bind "ctrl-u:execute-silent(bash -c update_system)+reload(bash -c list_all)+change-prompt(Package: )"
  --color 'pointer:green,marker:green'
  --header 'Package Installer - Tab: Select, Enter: Confirm | Ctrl-I: Installed, Ctrl-A: All, Ctrl-U: Update System'
  --prompt 'Package: '
)

selected=$(list_all | fzf "${fzf_args[@]}")
fzf_status=$?

if (( fzf_status != 0 )); then
  exit 130
fi

if [[ -n "$selected" ]]; then
  install=()
  remove=()

  while IFS= read -r entry; do
    pkg="${entry#" [✓] "}"
    pkg="${pkg#"[✓] "}"
    pkg="${pkg#"    "}"
    pkg="$(echo "$pkg" | awk '{print $NF}')"
    [[ -z "$pkg" ]] && continue

    if grep -Fxq "$pkg" "$INSTALLED_FILE"; then
      remove+=("$pkg")
    else
      install+=("$pkg")
    fi
  done <<< "$selected"

  if (( ${#install[@]} > 0 )); then
    echo "Installing: ${install[*]}"
    yay -S "${install[@]}"
  fi

  if (( ${#remove[@]} > 0 )); then
    echo "Removing: ${remove[*]}"
    yay -Rns "${remove[@]}"
  fi

  if command -v updatedb &>/dev/null; then
    nohup sudo updatedb >/dev/null 2>&1 &
  fi
fi
