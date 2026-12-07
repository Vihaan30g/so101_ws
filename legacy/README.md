# legacy/

`so101_position_control` and `so101_velocity_control` were the two first-generation
bridges (one TCP server and one ROS node per control mode). They are superseded by the
single `src/so101_bridge` package and are kept here only for reference. This folder is
outside `src/`, so colcon never builds it. They can be recovered from git history.

Do not run them next to `so101_bridge`: they would fight over the same serial port.
