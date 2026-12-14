# One-Command Environment Setup for Hunter Robots

[简体中文](README.zh-CN.md)

**Requirements** — Ubuntu 24.04 (`amd64` or `arm64`), internet access, administrator privileges.

## Install

Pre-check (offline, no sudo):

```bash
bash install.sh --check
```

Then run one install command:

| ROS repository | Install command |
| --- | --- |
| USTC mirror | `bash install.sh --ros-source ustc` |
| Official ROS repository | `bash install.sh --ros-source official` |

## Load the ROS environment

- **Bash** — `source /opt/ros/jazzy/setup.bash`
- **Zsh** — `source /opt/ros/jazzy/setup.zsh`
