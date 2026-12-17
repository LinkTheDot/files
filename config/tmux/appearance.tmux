# vim: filetype=tmux
#
# statusbar
# Refresh every minute: tmux-continuum saves from the status line, so with 0
# it only saved when something else redrew the status bar.
set-option -g   status-interval 60
set-option -g   status-justify left
set-option -g   status-left-length 20
set-option -g   status-left ' #h |'
set-option -g   status-right ' | %d-%m-%Y %H:%M #[default]'
set-option -g   status-style bg=default
