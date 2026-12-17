#!/bin/bash

# Brave Origin and Brave Browser profiles from before OhMyDebn's first-run
# seeds turned off Brave's product analytics and daily usage ping get them
# turned off here, once, at an update when that browser is closed (see
# ohmydebn-brave-analytics-off). New profiles get it from the seeds.
/usr/share/ohmydebn/bin/ohmydebn-brave-analytics-off || true
