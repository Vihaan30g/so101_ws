# SO-101 ROS 2 Workspace

### WORK IN PROGRESS

I am building a CV-based master arm to replace expensive classic master arms (which need expensive
actuators and 3D printing). After that, the arm will be trained with reinforcement learning and imitation
learning. More projects will be added here.

This workspace is for SO-101 arm development: URDF, MoveIt 2, MTC, Pinocchio kinematics, and the bridge
between ROS 2 and the LeRobot/Feetech hardware.

## Packages

| package | what | needs pinocchio? |
|---|---|---|
| **`so101_bridge`** | ROS 2 ⇄ LeRobot bridge: position + velocity control (switch by service), joint/current safety, localhost TCP. **Start here.** See [its README](src/so101_bridge/README.md). | no |
| `so101_description` | URDF, meshes, RViz | no |
| `so101_moveit_pkg`, `so101_mtc` | MoveIt 2 config, MoveIt Task Constructor pick & place | no (needs MoveIt) |
| `so101_kinematics`, `so101_bringup`, `so101_input_keyboard`, `so101_msgs` | first Cartesian-servo prototype (own TCP server, not the new bridge) | **yes** (kinematics, bringup) |
| `legacy/` (not built) | the old `so101_position_control` / `so101_velocity_control` | – |

Design and rationale: [SYSTEM_DESIGN.md](SYSTEM_DESIGN.md).

## Pinocchio vs. ROS/MoveIt: how the conflict is handled

Pinocchio comes from robotpkg in `/opt/openrobots`, which ships its own casadi/boost/urdfdom/…
libraries. Putting that on `LD_LIBRARY_PATH`/`PYTHONPATH` globally shadows ROS' libraries. So nothing global
is touched; instead **`tools/ros_shell.sh` opens a clean sub-shell** (`env -i bash --norc`: no `.bashrc`, no
conda, no `/opt/openrobots`). Closing the shell discards everything.

```bash
tools/ros_shell.sh                  # clean ROS 2 (+ MoveIt overlay if ~/ws_moveit2 exists). For so101_bridge, MoveIt, MTC.
tools/ros_shell.sh --pinocchio      # same, plus /opt/openrobots APPENDED (system libs keep priority). For kinematics/bringup.
tools/ros_shell.sh -- <command>     # run one command in that environment instead of an interactive shell
```

Each world has its own install tree so the two never mix: plain → `install/`, pinocchio → `install_pin/`.

```bash
# plain world (bridge, description, MoveIt, MTC)
tools/ros_shell.sh -- colcon build --packages-ignore so101_kinematics so101_bringup so101_input_keyboard
# pinocchio world
tools/ros_shell.sh --pinocchio -- colcon build --packages-select so101_kinematics so101_bringup \
      --build-base build_pin --install-base install_pin
```
(Tested here: `so101_bridge` builds in the plain shell with `/opt/openrobots` invisible, and
`so101_kinematics` builds in the `--pinocchio` shell. Your `~/.bashrc` is not modified; the sub-shell
reuses your Cyclone DDS and `ROS_DOMAIN_ID=42`.)

## Workstation setup (the machine with the arm)

1. **Get the code**: `git pull` in the workspace.
2. **LeRobot environment** (you already have one called `lerobot` on the workstation; check it):
   ```bash
   conda activate lerobot
   python -c "import lerobot, yaml; print('ok')"        # if yaml is missing: pip install pyyaml
   ```
   Do **not** `source` ROS in this terminal. The server must use the conda Python.
3. **Serial permission** (once): `sudo usermod -aG dialout $USER`, then log out/in. Find the port with
   `lerobot-find-port`. Set it in `src/so101_bridge/config/server.yaml` (`robot.serial_port`) if it is not `/dev/ttyACM0`.
4. **Calibration file**: the server reads LeRobot's calibration for `robot.id` (default `vihu2`,
   `~/.cache/huggingface/lerobot/calibration/robots/so_follower/vihu2.json`). **Check the gripper range**:
   `calib1.json` has 2040…2047 and `calib3.json` has 2046…2047 for the gripper (7 and 1 step wide: the gripper
   was not moved during that calibration). The server refuses to start on such a file. `calib2.json` (2044…3529) is fine.
5. **Build** the bridge (plain world):
   ```bash
   tools/ros_shell.sh -- colcon build --packages-select so101_bridge
   ```
6. **Test without the arm first**:
   ```bash
   python3 -m pytest src/so101_bridge/tests -q
   tools/ros_shell.sh -- ros2 launch so101_bridge bridge.launch.py start_server:=true simulate:=true
   ```
   then, in a second `tools/ros_shell.sh`: `ros2 topic echo /so101/status`, `ros2 service call /so101/set_mode ...`.
7. **Real arm, first run**: support the arm (torque goes off when the server exits).
   ```bash
   tools/ros_shell.sh -- ros2 launch so101_bridge bridge.launch.py start_server:=true \
        server_python:=$HOME/miniforge3/envs/lerobot/bin/python
   ```
   Read the printed limit table. Then check, in this order:
   - joint zero: command all zeros in position mode and compare the physical pose with the URDF zero
     (see "Joint angle zero" in the package README),
   - small position moves, then `set_mode velocity` and small velocities (e.g. 0.1 rad/s),
   - currents at rest / moving / gripping (`ros2 topic echo /so101/actual_joint_states --field effort`) and
     set `current_limit_ma` per joint,
   - one limit test at low speed toward a soft limit (the joint must stop on it).
8. **Keyboard teleop**: your existing teleop only needs to publish `JointState.velocity` to
   `/so101/command/velocity` (after `set_mode velocity`).

## Safety notes

The software limits do not replace a hardware emergency stop. Test at low speed with the arm clear of people
and obstacles. With `torque_off_on_exit: true` the arm goes limp when the server stops: support it.
