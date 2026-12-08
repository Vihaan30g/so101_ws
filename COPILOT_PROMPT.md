# Prompt for GitHub Copilot (run in the workstation workspace root)


The build already succeeds on this machine. Skip Step 1 except to re-run it once and confirm it is clean.


You are continuing work in this ROS 2 Humble workspace (`~/so101_ws`) for an SO-101 arm (Feetech STS3215 servos,
LeRobot driver). Read `README.md`, `SYSTEM_DESIGN.md` and `src/so101_bridge/README.md` first; they describe the
design and the decisions already made. Do not redesign; verify, fix and finish.

## Situation

The package `src/so101_bridge` was written on a laptop that has ROS but no LeRobot and no arm. It was verified there
only against a *simulated* servo bus (28 pytest tests pass, ROS build and an end-to-end simulated run worked). You are on
the workstation, which has the conda env with LeRobot (look under `~/miniforge3/envs/` or `~/miniconda3/envs/`,
probably named `lerobot`) and ROS 2 Humble. **You cannot move the arm; the human does all real-hardware runs.**
You may import LeRobot, inspect its source, and talk to nothing on the serial port unless a step below says the human
will do it.

Workspace scope: `src/` holds only `so101_bridge` and `so101_description`. Everything else is in `legacy/`
(never built, do not touch, do not move back). The bridge has no Pinocchio/MoveIt dependency.

Rules for the whole task:
- Do not modify `~/.bashrc`, the global/system Python, or any global environment variable. Use `tools/ros_shell.sh`
  (clean `env -i` sub-shell with ROS + this workspace) for every ROS command, and the conda env's own interpreter
  for LeRobot work. Never `pip install` into system Python; installing a missing package into the conda env is
  allowed but tell the human what you installed.
- Do not command hardware. Never run the server without `--simulate` and never open `/dev/ttyACM*`.
- Keep changes minimal and inside `src/so101_bridge`, `tools/`, and docs. Keep the 28 existing tests green and add tests for anything you fix.
- Report faithfully: if something fails, show the output; do not claim a check passed that you did not run.

## Step 1: get the build working

The first build on this machine failed (error lost). Delete stale artefacts and build only the two packages:

```bash
cd ~/so101_ws && rm -rf build install log
tools/ros_shell.sh -- colcon build --packages-select so101_bridge so101_description 2>&1 | tee /tmp/build.log
```
If anything fails, find the root cause (known earlier cause: forcing `rmw_cyclonedds_cpp` when it is not installed;
`tools/ros_shell.sh` now only uses Cyclone if installed). Fix it in the package/tool, rebuild until clean, and
tell the human the cause.

## Step 2: run the existing checks

```bash
python3 -m pytest src/so101_bridge/tests -q          # system python is fine, only needs pyyaml + pytest
tools/ros_shell.sh -- ros2 launch so101_bridge bridge.launch.py start_server:=true simulate:=true
```
Then, from a second `tools/ros_shell.sh`, check `ros2 topic echo --once /so101/status`,
`ros2 service call /so101/set_mode so101_bridge/srv/SetMode "{mode: velocity}"`, publish a velocity on
`/so101/command/velocity`, switch back to position, Ctrl-C the launch, and confirm port 50010 is free
(`ss -ltn | grep 50010`) and no `so101_server`/`bridge_node` process is left.

## Step 3: verify the LeRobot adapter against the REAL installed LeRobot (the main job)

`src/so101_bridge/server/so101_server/hardware.py` (`LeRobotHardware`) has never run against LeRobot. Using the conda
env's python, read the installed LeRobot source (find it with `python -c "import lerobot,sys;print(lerobot.__file__)"`)
and verify, without opening the serial port, every API the adapter uses. Write findings as a checklist.

1. Imports: `lerobot.robots.so_follower.config_so_follower.SOFollowerRobotConfig` and
   `lerobot.robots.so_follower.so_follower.SOFollower` exist; `SOFollowerRobotConfig` accepts `port`, `id`,
   and `calibration_dir`.
2. `SOFollower(...).bus` has `calibration` (dict of objects with `id, drive_mode, range_min, range_max`) populated
   from the calibration JSON, and `connect(calibrate=False)` behaves as assumed.
3. Bus methods and signatures: `sync_read(data_name, motors, *, normalize=..)`, `sync_write(data_name, values, *, normalize=..)`,
   `write(data_name, motor, value)`, `enable_torque(motors)`, `disable_torque(motors)`, `disconnect()`.
4. STS3215 control-table register names used: `Present_Position`, `Present_Current`, `Goal_Position`, `Goal_Velocity`,
   `Operating_Mode`, `Torque_Limit`, `Max_Torque_Limit`. For each: exists? address/size? which are sign-magnitude
   encoded (does `sync_write("Goal_Velocity", negative)` encode the sign bit correctly with `normalize=False`)?
   Does `Present_Current` need sign handling? Is the unit 6.5 mA?
5. Operating mode values: position = 0, velocity = 1. Does writing `Operating_Mode` need torque off, and does LeRobot
   touch a `Lock` register?
6. What `SOFollower.connect()` leaves behind (torque state, mode, Goal_Position handling, the gripper's
   `Max_Torque_Limit=500`/`Protection_Current=250`). Does it reset anything the server's start-up pinning relies on?
7. Anything deprecated or renamed in this LeRobot version (e.g. `FeetechMotorsBus` deprecations) that breaks or warns.
8. The calibration file location LeRobot actually uses for robot id `vihu2` (default
   `~/.cache/huggingface/lerobot/calibration/robots/so_follower/vihu2.json`). Print its gripper range and report whether the
   server's validation (`control.min_range_steps: 200`) would accept it. Do not edit the calibration file.

Fix every mismatch in `hardware.py` (and `config/server.yaml` if a default is wrong), adding an offline unit test
that uses a fake bus object with LeRobot's real method signatures where practical. Also run, with the conda python and
no serial access, a "construct everything" smoke test: `python src/so101_bridge/scripts/so101_server.py --simulate`
inside the conda env (needs `pyyaml`; tell the human if it must be installed).

## Step 4: code review for bugs

Review `src/so101_bridge` end to end (Python server, C++ node, launch, CMake, config) as an adversarial reviewer.
Prioritise safety logic: joint limit enforcement (`safety.py`, `controller.py`), over-current handling, mode-switch
ordering (goal pinned before torque on; zero velocity before leaving velocity mode), thread safety between the net thread
and the IO thread, socket cleanup and reconnect, and the protocol parsing in both languages
(`protocol.py` / `include/so101_bridge/protocol.hpp`). Fix real bugs with a regression test each; list anything
you are unsure about instead of silently changing behaviour. Do not change the agreed semantics:
soft limit = operating limit, hard limit = calibration range, no command-age watchdog, velocity is true servo velocity
(`rad/s * 4096/2pi` steps/s), arm joint zero is raw 2047 (`zero_reference: homing_pose`), gripper maps its calibrated
range linearly onto the URDF range, over-current = stop + reduce `Torque_Limit` + escalate to torque off.

## Step 5: prepare the human's hardware session

Do not run the arm. Instead produce `HARDWARE_TEST_PLAN.md` in the repo root: a short numbered checklist the human
follows with the real arm, with the exact commands for this machine (real conda python path, serial port found with
`lerobot-find-port` or `ls /dev/ttyACM*`, user in `dialout`), and what each step should show. Include, in order:
start the server alone with the arm supported and read the printed limit table; verify the joint zero pose against the URDF;
tiny position moves; `set_mode velocity` and 0.1 rad/s moves; approaching a soft limit at low speed (must stop on it);
reading currents at rest / moving / gripping (`ros2 topic echo /so101/actual_joint_states --field effort`, amperes)
and then setting `current_limit_ma` per joint in `config/server.yaml`; a gentle deliberate over-current test; killing
the ROS node and the server with Ctrl-C / `kill -9` and confirming the port and serial device are immediately reusable.
Put the values you could not decide (current limits) as clearly marked placeholders.

## Final report

Finish with: what failed and why, what you changed (file list), test results (pytest count, simulated end-to-end result),
the Step 3 checklist with pass/fail per item, unresolved doubts, and the exact commands the human should run next.
Commit nothing; leave changes in the working tree.
