# ==============================================================================
# STANDARD ANSI COLORS — used by setup.sh/reset.sh, which run before the Nord
# theme is applied, so they use the terminal's own color slots instead of
# fixed Nord truecolor values.
# ==============================================================================
# BLUE carries the section headers. It uses the palette's bright-blue slot
# explicitly (not just bold) because whether bold brightens a color is a
# terminal setting, and plain slot 34 is too dark on dark palettes. Bold stays
# for weight, so a pale bright-blue is still readable on light themes.
export CYAN=$'\e[36m'
export BLUE=$'\e[1;94m'
export GREEN=$'\e[32m'
export YELLOW=$'\e[33m'
export RED=$'\e[31m'
