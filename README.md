# Hunter Ubuntu 24.04 Installer

[简体中文](README.zh-CN.md)

Installs ROS 2 Jazzy Desktop, system dependencies for `hunter_deploy`, and Encos packages. The installer also upgrades Ubuntu packages and enables SSH at boot.

**Requirements** — Ubuntu 24.04 (`amd64` or `arm64`), internet access, and administrator privileges.

## Install dependencies and build hunter_deploy

Place `env_installer` and `hunter_deploy` side by side. The repository ships amd64 libraries. **On arm64**, first replace the libraries in `hunter_deploy/src/ec_controller/thirdparty/onnxruntime/lib` with the arm64 build of ONNX Runtime 1.28.1.

As a regular user, run these commands in `hunter_deploy`. The first checks the ONNX Runtime architecture and local packages offline. The second runs the installer and builds the workspace.

```bash
./setup.sh --check --installer-dir ../env_installer
./setup.sh --ros-source ustc --installer-dir ../env_installer
```

## Install dependencies only

Run `bash install.sh --check` in the installer directory to check Ubuntu and preview the selected Encos packages and direct APT dependencies. This offline check runs as a regular user.

To install, run one command from the table. The installer updates existing ROS 2 repository URLs and creates an entry if needed. APT resolves the dependencies of Jazzy Desktop, the controllers and Encos together.

| ROS repository | Install command |
| --- | --- |
| USTC mirror | `bash install.sh --ros-source ustc` |
| Official ROS repository | `bash install.sh --ros-source official` |

If the ROS signing key is missing, the installer downloads it from the FishROS mirror and verifies its fingerprint. This step requires no GitHub access.

## Load the ROS environment

- **Bash** — `source /opt/ros/jazzy/setup.bash`
- **Zsh** — `source /opt/ros/jazzy/setup.zsh`

After installing dependencies separately, run `./setup.sh --build-only` in `hunter_deploy`, then run `source install/setup.bash` to load the workspace.

The optional `joint_mode_slider` tool also requires an external ROS workspace that provides `robot_interfaces.srv.FsmState`. Source that workspace before using the tool. The default controller and radio work without this interface.
