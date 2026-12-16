#!/bin/bash

# Oh My Pi installed before OhMyDebn turned off its own update check and
# auto-update gets them turned off here, once (see ohmydebn-omp-updates-off).
# Without Oh My Pi this does nothing; its installer does it later.
/usr/share/ohmydebn/bin/ohmydebn-omp-updates-off || true
