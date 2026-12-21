#!/usr/bin/env bash
# Disposable CI container only. Never run this against a personal installation.
set -euo pipefail
[[ -f /.dockerenv && -d /src/tests && $EUID == 0 ]]
cat /etc/os-release
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y sudo dbus-x11 cinnamon-common nemo-data
useradd -m -s /bin/bash tester
echo 'tester ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/tester
cp -R /src /home/tester/mint-config
cd /home/tester/mint-config
for f in *.sh helpers/*.sh tools/*.sh home/.bashrc; do bash -n "$f"; done
# Skip external personal clones and appearance downloads in the disposable copy.
echo 'CLONE_REPOS=()' > helpers/repo-list.sh
echo 'exit 0' > helpers/appearance.sh
chown -R tester:tester .
sudo -Hu tester dbus-run-session -- bash -ec '
    cp ~/.bashrc ~/original
    bash setup.sh
    source /etc/profile.d/mint-config.sh
    test "$MINT_CONFIG_PATH" = "$PWD"
    test "$(readlink ~/.bashrc)" = "$PWD/home/.bashrc"
    test -x /usr/local/bin/twk
    twk --list
    bash -ic "type inst uinst cup upp; _pkg_list | grep -x git"
    find data etc -name "*.json" -exec jq empty {} +
    bash setup.sh
    printf "y\n" | bash reset.sh
    test ! -L ~/.bashrc
    cmp ~/original ~/.bashrc
    test ! -L /usr/local/bin/twk
    test ! -e /etc/profile.d/mint-config.sh
'
