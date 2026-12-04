#!/bin/sh
# /etc/profile resets PATH in login shells.
export PATH="/opt/rex/usr/bin:${HOME}/.local/bin:${PATH}"
