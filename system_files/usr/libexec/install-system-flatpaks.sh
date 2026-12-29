#!/bin/bash
set -uo pipefail

LIST="/usr/share/hurunagus/flatpaks.list"
[[ -f "$LIST" ]] || exit 0

# Ensure the Flathub remote exists (idempotent), but keep going if it does not:
# an individual app failure should never abort the rest of the list. The Arch
# flatpak package ships the .flatpakrepo file under /usr/share; fall back to
# the canonical URL if it is ever absent.
remote_src="/usr/share/flatpak/remotes.d/flathub.flatpakrepo"
[[ -f "$remote_src" ]] || remote_src="https://dl.flathub.org/repo/flathub.flatpakrepo"
if ! flatpak remote-add --system --if-not-exists flathub "$remote_src"; then
    echo "warning: could not add the Flathub remote; flatpak installs may fail" >&2
fi

declare -A installed=()
while IFS= read -r app; do
    installed["$app"]=1
done < <(flatpak list --system --app --columns=application 2>/dev/null || true)

failed=()
while IFS= read -r app; do
    # Tolerate the advertised payload format: drop an inline "  # summary"
    # comment and surrounding whitespace (a comment-only line trims to empty).
    app="${app%%#*}"
    app="${app#"${app%%[![:space:]]*}"}"
    app="${app%"${app##*[![:space:]]}"}"
    [[ -z "$app" ]] && continue

    if [[ -n "${installed[$app]:-}" ]]; then
        continue
    fi

    echo "Installing missing flatpak: $app"
    if flatpak install --system -y flathub "$app"; then
        installed["$app"]=1
    else
        echo "warning: failed to install $app; continuing" >&2
        failed+=("$app")
    fi
done < "$LIST"

if (( ${#failed[@]} )); then
    echo "The following Flatpaks could not be installed:" >&2
    printf '  %s\n' "${failed[@]}" >&2
    echo "They will be retried on the next boot." >&2
fi

# Always succeed: one unavailable app must not fail the boot transaction.
exit 0
