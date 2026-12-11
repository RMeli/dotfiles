.PHONY: help bashshell conda starship nvim zed module tmux opencode skills

.DEFAULT_GOAL := help

help:
	@echo "Targets:"
	@echo "  bashshell  - soft link bash files"
	@echo "  conda      - soft link .condarc"
	@echo "  starship   - soft link starship.toml"
	@echo "  nvim       - soft link .config/nvim"
	@echo "  zed        - soft link .config/zed/settings.json"
	@echo "  module     - soft link modulerc and modulefiles"
	@echo "  tmux       - soft link tmux.conf and clone tpm"
	@echo "  opencode   - soft link opencode config"
	@echo "  skills     - soft link agent skills into ~/.agents/skills and ~/.claude/skills"

bashshell:
	@echo "Soft link bash files"
	ln -sf ${PWD}/bash_profile ${HOME}/.bash_profile
	ln -sf ${PWD}/bash/aliases.sh ${HOME}/.aliases.sh
	ln -sf ${PWD}/bash/functions.sh ${HOME}/.functions.sh

conda:
	ln -sf ${PWD}/condarc ${HOME}/.condarc

starship:
	@echo "Soft link starship.toml"
	mkdir -p ${HOME}/.config
	ln -sf ${PWD}/starship.toml ${XDG_CONFIG_HOME}/starship.toml

nvim:
	@echo ">>> Soft link .config/nvim"
	ln -sf ${PWD}/config/nvim ${XDG_CONFIG_HOME}/nvim

zed:
	@echo ">>> Soft link .config/zed/settings.json"
	mkdir -p ${XDG_CONFIG_HOME}/zed
	ln -sf ${PWD}/config/zed/settings.json ${XDG_CONFIG_HOME}/zed/settings.json

module:
	ln -sf ${PWD}/modulerc ${HOME}/.modulerc
	ln -sf ${PWD}/modulefiles ${HOME}/.modulefiles

tmux:
	# tmux does not support XDG_CONFIG_HOME
	mkdir -p ~/.config/tmux
	ln -sf ${PWD}/tmux.conf ~/.tmux.conf
	git clone --depth 1 https://github.com/tmux-plugins/tpm ~/.config/tmux/plugins/tpm

opencode:
	#mv ${XDG_CONFIG_HOME}/opencode ${XDG_CONFIG_HOME}/opencode.bak
	ln -sf ${PWD}/opencode ${XDG_CONFIG_HOME}/opencode

skills:
	@echo ">>> Soft link agent skills"
	mkdir -p ${HOME}/.agents ${HOME}/.claude
	rm -rf ${HOME}/.agents/skills ${HOME}/.claude/skills
	ln -sfn ${PWD}/skills ${HOME}/.agents/skills
	ln -sfn ${PWD}/skills ${HOME}/.claude/skills
