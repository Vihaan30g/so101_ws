#!/usr/bin/env bash
# Opens a CLEAN sub-shell for this workspace. Nothing global is modified: it runs
# `env -i bash --norc`, so ~/.bashrc, conda and /opt/openrobots are NOT inherited.
#
#   tools/ros_shell.sh                 plain ROS 2 (+ MoveIt if ~/ws_moveit2 exists)   -> so101_bridge, MoveIt pkgs
#   tools/ros_shell.sh --pinocchio     additionally exposes /opt/openrobots (pinocchio) -> so101_kinematics, so101_bringup
#   tools/ros_shell.sh --no-moveit     skip the MoveIt overlay
# Extra args after `--` are run as a command instead of an interactive shell:
#   tools/ros_shell.sh -- colcon build --packages-select so101_bridge
set -euo pipefail
WS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROS_DISTRO_NAME="${ROS_DISTRO_NAME:-humble}"
PIN=0; MOVEIT=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pinocchio) PIN=1;;
    --no-moveit) MOVEIT=0;;
    --) shift; break;;
    *) echo "unknown option $1"; exit 1;;
  esac; shift
done
if [[ $# -gt 0 ]]; then CMD=("$@"); else CMD=(bash --norc -i); fi

INIT="$(mktemp)"
{
  echo "rm -f $INIT"                       # the init file deletes itself once read
  echo "source /opt/ros/${ROS_DISTRO_NAME}/setup.bash"
  [[ $MOVEIT == 1 && -f "$HOME/ws_moveit2/install/setup.bash" && ! -f "$HOME/ws_moveit2/install/COLCON_IGNORE" ]] \
     && echo "source $HOME/ws_moveit2/install/setup.bash"
  if [[ $PIN == 1 ]]; then
    # APPENDED, never prepended: the system/ROS libraries must keep priority.
    echo 'export CMAKE_PREFIX_PATH="$CMAKE_PREFIX_PATH:/opt/openrobots"'
    echo 'export PKG_CONFIG_PATH="${PKG_CONFIG_PATH:+$PKG_CONFIG_PATH:}/opt/openrobots/lib/pkgconfig"'
    echo 'export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}/opt/openrobots/lib"'
    echo 'export PYTHONPATH="${PYTHONPATH:+$PYTHONPATH:}/opt/openrobots/lib/python3.10/site-packages"'
    echo 'export PATH="$PATH:/opt/openrobots/bin"'
  fi
  # overlays of this workspace (separate install trees for the two worlds)
  if [[ $PIN == 1 ]]; then
    echo "[[ -f $WS/install_pin/setup.bash ]] && source $WS/install_pin/setup.bash"
  else
    echo "[[ -f $WS/install/setup.bash ]] && source $WS/install/setup.bash"
  fi
  echo "export ROS_DOMAIN_ID=\${ROS_DOMAIN_ID:-42}"
  echo "cd $WS"
  [[ ${#CMD[@]} -gt 0 ]] && printf 'exec'; printf ' %q' "${CMD[@]}"; echo
} > "$INIT"

# Keep the DDS you already use: the caller's RMW_IMPLEMENTATION, or Cyclone if you have it
# (laptop), otherwise ROS' default (FastDDS). Never force one that is not installed.
RMW="${RMW_IMPLEMENTATION:-}"
if [[ -z "$RMW" && -d "/opt/ros/${ROS_DISTRO_NAME}/share/rmw_cyclonedds_cpp" ]]; then
  RMW=rmw_cyclonedds_cpp
fi
if [[ -n "$RMW" && ! -d "/opt/ros/${ROS_DISTRO_NAME}/share/${RMW}" ]]; then RMW=""; fi
exec env -i HOME="$HOME" USER="${USER:-}" TERM="${TERM:-xterm}" DISPLAY="${DISPLAY:-}" \
  ${RMW:+RMW_IMPLEMENTATION=$RMW} \
  PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
  bash --norc --noprofile "$INIT"
