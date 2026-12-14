import os

from ament_index_python.packages import get_package_share_directory

from launch import LaunchDescription
from launch.actions import DeclareLaunchArgument, IncludeLaunchDescription, TimerAction
from launch.launch_description_sources import PythonLaunchDescriptionSource
from launch.substitutions import Command, LaunchConfiguration

from launch_ros.actions import Node
from launch_ros.parameter_descriptions import ParameterValue
from launch.actions import DeclareLaunchArgument, IncludeLaunchDescription, TimerAction, SetEnvironmentVariable


def generate_launch_description():

    use_camera = LaunchConfiguration("use_camera")
    world = LaunchConfiguration("world")

    pkg_description = get_package_share_directory("robot_description")
    pkg_gazebo = get_package_share_directory("robot_gazebo")
    pkg_gazebo_ros = get_package_share_directory("gazebo_ros")
    pkg_slam = get_package_share_directory("robot_slam")

        # Make the package's models visible to Gazebo and stop it hanging on the online model database.
    models_path = os.path.join(pkg_gazebo, "models")
    existing_model_path = os.environ.get("GAZEBO_MODEL_PATH", "")
    set_model_path = SetEnvironmentVariable(
        "GAZEBO_MODEL_PATH",
        models_path + (":" + existing_model_path if existing_model_path else ""),
    )
    disable_model_db = SetEnvironmentVariable("GAZEBO_MODEL_DATABASE_URI", "")

    default_world = os.path.join(
        pkg_gazebo,
        "worlds",
        "hospital.world"
    )

    declare_world = DeclareLaunchArgument(
        "world",
        default_value=default_world,
        description="Full path to the Gazebo world file to load.",
    )

    declare_use_camera = DeclareLaunchArgument(
        "use_camera",
        default_value="true",
        description="Spawn robot with the depth camera included. "
                     "Leave false for Cartographer/SLAM Toolbox runs; "
                     "set true only when this robot will be used with RTAB-Map.",
    )

    xacro_file = os.path.join(
        pkg_description,
        "urdf",
        "robot.urdf.xacro"
    )

    # NOTE: gazebo_ros2_control hands robot_description to controller_manager
    # as a CLI-style "--param robot_description:=<xml>" override. rcl's
    # argument parser has a length limit for override rules, and this
    # URDF (with xacro's banner comment + inline doc comments) exceeds it,
    # crashing with "parser error Couldn't parse parameter override rule
    # ... arguments.c:343" even after flattening newlines.
    #
    # Fix: parse/re-serialize through Python's stdlib ElementTree, which
    # safely drops comments as a side effect (no regex, so no risk of
    # eating real tags the way sed did) and produces compact single-line
    # output, bringing the string under the limit.
    robot_description_content = Command([
        "bash -c \"xacro ", xacro_file, " use_camera:=", use_camera,
        " | python3 -c 'import sys,xml.etree.ElementTree as ET; "
        "sys.stdout.write(ET.tostring(ET.fromstring(sys.stdin.read()),encoding=\\\"unicode\\\"))' "
        "| tr -s '\\n' ' '\""
    ])

    robot_description = ParameterValue(
        robot_description_content,
        value_type=str
    )

    gazebo = IncludeLaunchDescription(
        PythonLaunchDescriptionSource(
            os.path.join(
                pkg_gazebo_ros,
                "launch",
                "gazebo.launch.py"
            )
        ),
        launch_arguments={
            "world": world,
            "verbose": "true",
        }.items(),
    )

    robot_state_publisher = Node(
        package="robot_state_publisher",
        executable="robot_state_publisher",
        name="robot_state_publisher",
        output="screen",
        parameters=[
            {
                "robot_description": robot_description,
                "use_sim_time": True,
            }
        ],
    )

    spawn_robot = Node(
        package="gazebo_ros",
        executable="spawn_entity.py",
        name="spawn_robot_ws",
        output="screen",
        arguments=[
            "-entity", "robot_ws",
            "-topic", "robot_description",
            "-z", "0.01",
        ],
    )

    delayed_spawn = TimerAction(
        period=2.0,
        actions=[spawn_robot],
    )

    # ---------------------------------------------------------------
    # Scan filter: /scan (raw lidar from Gazebo) -> /scan_filtered
    # Used by SLAM Toolbox and Nav2 (AMCL / costmaps).
    # Config: robot_slam/config/scan_filter.yaml
    # ---------------------------------------------------------------
    scan_filter = IncludeLaunchDescription(
        PythonLaunchDescriptionSource(
            os.path.join(pkg_slam, "launch", "scan_filter.launch.py")
        ),
        launch_arguments={"use_sim_time": "true"}.items(),
    )

    # ---------------------------------------------------------------
    # ros2_control: spawn diff_drive_controller + joint_state_broadcaster
    # Delayed so Gazebo and controller_manager are fully up first.
    # ---------------------------------------------------------------
    spawn_diff_drive = TimerAction(
        period=10.0,
        actions=[
            Node(
                package="controller_manager",
                executable="spawner",
                name="diff_drive_spawner",
                arguments=["diff_drive_controller", "--controller-manager", "/controller_manager"],
                output="screen",
            )
        ],
    )

    spawn_joint_state_broadcaster = TimerAction(
        period=10.0,
        actions=[
            Node(
                package="controller_manager",
                executable="spawner",
                name="joint_state_broadcaster_spawner",
                arguments=["joint_state_broadcaster", "--controller-manager", "/controller_manager"],
                output="screen",
            )
        ],
    )

    return LaunchDescription([
        declare_world,
        declare_use_camera,
        set_model_path,
        disable_model_db,
        gazebo,
        robot_state_publisher,
        delayed_spawn,
        scan_filter,
        spawn_joint_state_broadcaster,
        spawn_diff_drive,
    ])