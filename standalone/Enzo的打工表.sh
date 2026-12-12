#!/bin/sh
# Name: Enzo的打工表
# Author: Enzo
# Icon: /mnt/us/kindle-calendar/enzo-calendar-cover.png
# DontUseFBInk

nohup sh /mnt/us/kindle-calendar/standalone/native_standalone.sh \
    >> /mnt/us/kindle-calendar/standalone.log 2>&1 </dev/null &
exit 0
