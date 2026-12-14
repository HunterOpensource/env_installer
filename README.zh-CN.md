# Hunter Ubuntu 24.04 安装程序

[English](README.md)

安装 ROS 2 Jazzy Desktop、`hunter_deploy` 系统依赖和 Encos 软件包。脚本会升级 Ubuntu 软件包，并启用 SSH 开机启动。

**运行要求**　Ubuntu 24.04（`amd64` 或 `arm64`）、网络连接和管理员权限。

## 安装依赖并编译 hunter_deploy

将 `env_installer` 和 `hunter_deploy` 放在同一父目录下。仓库自带 amd64 库。**若使用 arm64**，请先将 `hunter_deploy/src/ec_controller/thirdparty/onnxruntime/lib` 中的库换为 arm64 版 ONNX Runtime 1.28.1。

用普通用户在 `hunter_deploy` 中运行以下命令。第一条离线检查 ONNX Runtime 架构和本地安装包，第二条调用安装器并编译工作区。

```bash
./setup.sh --check --installer-dir ../env_installer
./setup.sh --ros-source ustc --installer-dir ../env_installer
```

## 单独安装依赖

在安装器目录运行 `bash install.sh --check` 可离线检查系统、查看当前架构选中的 Encos 安装包及直接安装的 APT 依赖。预检无需管理员权限。

安装时运行下表中的一条命令。安装程序会更新现有 ROS 2 源地址，缺少可用条目时会创建。APT 会自动补齐 Jazzy Desktop、控制器和 Encos 所需的底层依赖。

| ROS 软件源 | 安装命令 |
| --- | --- |
| 中科大镜像 | `bash install.sh --ros-source ustc` |
| ROS 官方源 | `bash install.sh --ros-source official` |

缺少 ROS 签名公钥时，安装程序会从鱼香 ROS 镜像下载并校验公钥。此步骤无需访问 GitHub。

## 加载 ROS 环境

- **Bash**　`source /opt/ros/jazzy/setup.bash`
- **Zsh**　`source /opt/ros/jazzy/setup.zsh`

单独安装依赖后，在 `hunter_deploy` 中运行 `./setup.sh --build-only` 编译，再执行 `source install/setup.bash` 加载工作区。

可选的关节调试工具 `joint_mode_slider` 还需要提供 `robot_interfaces.srv.FsmState` 的外部 ROS 工作区。使用该工具前请加载对应工作区。默认控制器和遥控器无需此接口。
