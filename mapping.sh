#!/bin/bash
# Mapping launcher for the single robot URDF.
# Usage: ./mapping.sh [world_name | number | path]
#   ./mapping.sh                (interactive: pick world, then SLAM method)
#   ./mapping.sh warehouse      (keyword)
#   ./mapping.sh 2              (world number from the list)
#   ./mapping.sh /abs/path/custom.world

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/launch_common.sh"

usage() {
    echo "Usage: $0 [world_name_or_number_or_path]"
    echo "Examples:"
    echo "  $0"
    echo "  $0 hospital"
    echo "  $0 warehouse"
    echo "  $0 2"
    echo "  $0 /absolute/path/to/custom.world"
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi
if [[ "$#" -gt 1 ]]; then
    echo "Error: too many arguments."
    usage
    exit 1
fi

# Source ROS 2 and the workspace before resolving installed package paths.
source /opt/ros/humble/setup.bash
source "$HOME/robot_ws/install/setup.bash"

load_worlds || exit 1

WORLD_ARG="${1:-}"
if [[ -z "$WORLD_ARG" ]]; then
    prompt_world || exit 1
fi

if ! WORLD_FILE="$(resolve_world "$WORLD_ARG")"; then
    echo "World not found: $WORLD_ARG"
    echo "Looked in: $WORLD_DIR (or the path supplied)"
    echo
    echo "Available Gazebo worlds:"
    print_worlds
    exit 1
fi

# Choose the SLAM method before stopping any running processes.
echo
echo "Select mapping method:"
echo "1) SLAM Toolbox"
echo "2) Cartographer"
read -r -p "Enter your choice [1-2]: " choice

case "$choice" in
    1)
        SLAM_LAUNCH=(ros2 launch robot_slam slam.launch.py use_rviz:=true)
        SLAM_LOG_NAME="slam.log"
        SLAM_NAME="SLAM Toolbox"
        ;;
    2)
        SLAM_LAUNCH=(ros2 launch robot_slam cartographer.launch.py use_rviz:=true)
        SLAM_LOG_NAME="cartographer.log"
        SLAM_NAME="Cartographer"
        ;;
    *)
        echo "Invalid choice. Select 1 or 2."
        exit 1
        ;;
esac

# Cleanup previous ROS 2 / Gazebo processes only after validating selections.
echo "Cleaning up previous ROS2/Gazebo processes..."
"$SCRIPT_DIR/kill.sh"
sleep 2

BASE_LOG_DIR="$HOME/robot_ws/src/robot/logs"
mkdir -p "$BASE_LOG_DIR"
run_index=1
while [[ -d "$BASE_LOG_DIR/log$run_index" ]]; do
    run_index=$((run_index + 1))
done
RUN_DIR="$BASE_LOG_DIR/log$run_index"
mkdir -p "$RUN_DIR"

echo "Starting Gazebo with robot URDF and world: $WORLD_FILE"
ros2 launch robot_gazebo gazebo.launch.py "world:=$WORLD_FILE" use_camera:=false \
    > "$RUN_DIR/gazebo.log" 2>&1 &
GAZEBO_PID=$!

sleep 10

echo "Starting $SLAM_NAME..."
"${SLAM_LAUNCH[@]}" > "$RUN_DIR/$SLAM_LOG_NAME" 2>&1 &
SLAM_PID=$!

sleep 5

echo
echo "========================================="
echo "Mapping started successfully!"
echo "World: $WORLD_FILE"
echo "Gazebo PID: $GAZEBO_PID"
echo "$SLAM_NAME PID: $SLAM_PID"
echo "Logs saved in: $RUN_DIR"
echo "========================================="

echo "Starting Teleop in a separate terminal..."
gnome-terminal -- bash -c '
source /opt/ros/humble/setup.bash
source "$HOME/robot_ws/install/setup.bash"
ros2 run teleop_twist_keyboard teleop_twist_keyboard
exec bash'