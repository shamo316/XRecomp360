#!/bin/sh
# Runs in the new Linux system each time the app starts, from the folder "app" on Windows. The first time it installs Python, which the app's own program needs.
# Then it copies the app into Linux, so that the Windows folder can be moved or replaced.
set -e
export DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8
if ! command -v python3 > /dev/null || ! command -v mount > /dev/null || ! [ -d /etc/ssl/certs ]; then
  echo "Installing Python in the Linux system. This happens once."
  for pause in 5 15 30 0; do
    if apt-get update -q -o APT::Update::Error-Mode=any -o Acquire::Retries=5 && apt-get install -y -q -o Acquire::Retries=5 --no-install-recommends python3 ca-certificates mount curl; then break; fi
    [ $pause != 0 ] || { echo "Python could not be installed. Check the internet connection."; exit 1; }
    echo "Trying again in $pause seconds"; sleep $pause
  done
fi
mkdir -p /opt/xrecomp360; rm -rf /opt/xrecomp360/app.new; mkdir /opt/xrecomp360/app.new
cp -r ./. /opt/xrecomp360/app.new/
# An unzip program can have changed the ends of lines, and files from Windows have no modes.
find /opt/xrecomp360/app.new -type d -exec chmod 755 {} +; find /opt/xrecomp360/app.new -type f -exec chmod 644 {} +
find /opt/xrecomp360/app.new -name '*.sh' -exec chmod 755 {} +
rm -rf /opt/xrecomp360/app; mv /opt/xrecomp360/app.new /opt/xrecomp360/app
mkdir -p /var/lib/xrecomp360/logs; : > /var/lib/xrecomp360/logs/server.log
echo "The app is ready in Linux."
