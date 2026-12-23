# Managed by pika.
set -gx EDITOR {{EDITOR}}
fish_add_path $HOME/.local/bin $HOME/.cargo/bin
command -q eza; and alias ll 'eza -la --git'
alias k 'cd {{KERNEL_DIR}}'
command -q starship; and starship init fish | source
command -q zoxide; and zoxide init fish | source
