#!/bin/bash

# Brave Origin profiles from before OhMyDebn's first-run seed turned off
# Brave's product analytics and daily usage ping get them turned off here,
# once, at an update when Brave is closed (see
# ohmydebn-brave-origin-analytics-off). New profiles get it from the seed.
/usr/share/ohmydebn/bin/ohmydebn-brave-origin-analytics-off || true
