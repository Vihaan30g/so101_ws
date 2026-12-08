# SO-101 ROS 2 Workspace

### WORK IN PROGRESS

I am building a CV-based master arm to replace expensive classic master arms (which need expensive
actuators and 3D printing). After that, the arm will be trained with reinforcement learning and imitation
learning. More projects will be added here.

This workspace is for SO-101 arm development: URDF, MoveIt 2, MTC, Pinocchio kinematics, and the bridge
between ROS 2 and the LeRobot/Feetech hardware.

## Packages

| package | what |
|---|---|
| **`so101_bridge`** | ROS 2 ⇄ LeRobot bridge: position + velocity control (switch by service), joint/current safety, localhost TCP. See [its README](src/so101_bridge/README.md). |
| `so101_description` | URDF, meshes, RViz |
| `legacy/` (never built) | everything else from earlier iterations: MoveIt config, MTC, Pinocchio kinematics, Cartesian-servo bringup, keyboard teleop, the two old bridges. They are outside `src/`, so colcon ignores them. Move one back into `src/` to use it again. |

Design and rationale: [SYSTEM_DESIGN.md](SYSTEM_DESIGN.md).

## Clean environment

`tools/ros_shell.sh` opens a clean sub-shell (`env -i bash --norc`: no `.bashrc`, no conda, no
`/opt/openrobots`) with ROS 2 and this workspace sourced. Nothing global is modified; closing it discards everything.

```bash
tools/ros_shell.sh                                            # interactive
tools/ros_shell.sh -- colcon build --packages-select so101_bridge so101_description
```
It keeps your DDS choice (`RMW_IMPLEMENTATION` if set, Cyclone if installed, else FastDDS).
Delete stale `build/ install/ log/` once after pulling this layout.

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
4. **Calibration file**: the server reads LeRobot's calibration for `robot.id` (default `calib2`,
   `~/.cache/huggingface/lerobot/calibration/robots/so_follower/calib2.json`). **Check the gripper range**:
   `calib1.json` has 2040…2047 and `calib3.json` has 2046…2047 for the gripper (7 and 1 step wide: the gripper
   was not moved during that calibration). The server refuses to start on such a file. `calib2.json` (2044…3529) is fine.
5. **Build** the bridge (plain world):
   ```bash
   tools/ros_shell.sh -- colcon build --packages-select so101_bridge so101_description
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
8. **Teleop**: any node that publishes `JointState.velocity` to `/so101/command/velocity` (after `set_mode velocity`).

## Safety notes

The software limits do not replace a hardware emergency stop. Test at low speed with the arm clear of people
and obstacles. With `torque_off_on_exit: true` the arm goes limp when the server stops: support it.
