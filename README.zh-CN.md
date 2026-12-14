# Hunter 实机环境一键安装

[English](README.md)

**运行要求**　Ubuntu 24.04（`amd64` 或 `arm64`）、网络连接、管理员权限。

## 安装

预检（离线，无需管理员权限）：

```bash
bash install.sh --check
```

安装时运行下表中的一条命令：

| ROS 软件源 | 安装命令 |
| --- | --- |
| 中科大镜像 | `bash install.sh --ros-source ustc` |
| ROS 官方源 | `bash install.sh --ros-source official` |

## 加载 ROS 环境

- **Bash**　`source /opt/ros/jazzy/setup.bash`
- **Zsh**　`source /opt/ros/jazzy/setup.zsh`
