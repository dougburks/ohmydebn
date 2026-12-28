#!/bin/bash
#
# extract-packages.sh: Shared helpers for pulling package name lists out of
# the repo's own package-management scripts. Sourced by both apt-checks.sh
# and consistency.sh so the two don't drift out of sync on how they parse
# these files. Depends on these variables being set by the caller:
#   DEPENDENCIES_SH, POWER_USER_SH, REMOVE_ALL_SH, BUILD_SCRIPT

# Package names from dependencies.sh's PACKAGES=( ... ) array.
extract_dependencies_sh_packages() {
  sed -n '/^PACKAGES=(/,/^)/p' "$DEPENDENCIES_SH" |
    grep -v '^PACKAGES=(\|^)' | sed 's/#.*//' | tr -s ' \t' '\n' | grep -v '^\s*$'
}

# Package names passed to ohmydebn-pkg-install-optional in power-user.sh
# (spans a couple of continuation lines, ends at the trailing `||`).
extract_power_user_sh_packages() {
  awk '/ohmydebn-pkg-install-optional/{p=1} p{print} p && /\|\|/{p=0}' "$POWER_USER_SH" |
    sed 's#.*/ohmydebn-pkg-install-optional##; s/||.*//; s/\\$//' |
    tr -s ' \t' '\n' | grep -v '^\s*$'
}

# Packages and patterns ohmydebn-pkg-remove-all-optional purges, from its
# DISTRO_APPS and OHMYDEBN_APPS lists of "<package>|<name>" lines (firefox*,
# which it adds separately, isn't among them).
extract_removal_packages() {
  sed -n '/^\(DISTRO\|OHMYDEBN\)_APPS=(/,/^)/p' "$REMOVE_ALL_SH" |
    sed -n 's/^  "\([^|"]*\)|.*/\1/p'
}

# The "<script>" of each "<package>|<script>|<name>" line in its DEDICATED
# list: apps removed by their own ohmydebn-<script>-remove.
extract_removal_scripts() {
  sed -n '/^DEDICATED=(/,/^)/p' "$REMOVE_ALL_SH" |
    sed -n 's/^  "[^|"]*|\([^|"]*\)|.*/\1/p'
}

# Category A hard --depends packages from the sibling fpm build repo, if present.
# Just the package name: a versioned one is quoted ("name (>= 1.0)"), and
# its quote and version used to come through as the name.
extract_fpm_hard_depends() {
  [[ -f "$BUILD_SCRIPT" ]] || return 0
  grep -oP '(?<=--depends )"?\K[a-z0-9][a-z0-9.+-]*' "$BUILD_SCRIPT"
}
