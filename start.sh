#!/bin/bash
# Navigation launcher for the single robot URDF.
# Usage:
#   ./start.sh                                   (interactive: pick world, then map)
#   ./start.sh warehouse                         (keyword: world AND map = warehouse)
#   ./start.sh warehouse hospital                (world = warehouse, map = hospital)
#   ./start.sh 2 1                               (world number 2, map number 1)
#   ./start.sh --world warehouse --map hospital
#   ./start.sh --world /path/custom.world --map /path/map.yaml
#
# World/map can be given as a name, a list number, or a file path.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/launch_common.sh"

usage() {
    echo "Usage: $0 [--world world] [--map map]"
    echo "       $0 [keyword]            (world and map both from the keyword)"
    echo "       $0 [world] [map]"
    echo
    echo "world/map can be a name, a list number, or a file path."
    echo
    echo "Examples:"
    echo "  $0"
    echo "  $0 warehouse                (world and map 'warehouse')"
    echo "  $0 warehouse hospital       (world warehouse, map hospital)"
    echo "  $0 2 1                      (world #2, map #1 from the lists)"
    echo "  $0 --world warehouse        (prompts for the map)"
    echo "  $0 --world /tmp/custom.world --map /tmp/custom.yaml"
    echo
    load_maps
    echo "Available maps in $MAP_DIR:"
    print_maps
}

WORLD_ARG=""
MAP_ARG=""
MAP_FROM_WORLD=0
KEYWORD=""
POSITIONAL=()
while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --world|-w)
            if [[ "$#" -lt 2 ]]; then
                echo "Error: --world requires a value."
                usage
                exit 1
            fi
            WORLD_ARG="$2"
            shift 2
            ;;
        --map|-m)
            if [[ "$#" -lt 2 ]]; then
                echo "Error: --map requires a value."
                usage
                exit 1
            fi
            MAP_ARG="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            POSITIONAL+=("$@")
            break
            ;;
        -* )
            echo "Unknown option: $1"
            usage
            exit 1
            ;;
        *)
            POSITIONAL+=("$1")
            shift
            ;;
    esac
done

# Positional handling:
#   one argument  -> keyword used for BOTH world and map
#                    (if --world is already given, it is the map instead)
#   two arguments -> WORLD MAP
if [[ "${#POSITIONAL[@]}" -eq 1 ]]; then
    if [[ -n "$WORLD_ARG" && -z "$MAP_ARG" ]]; then
        MAP_ARG="${POSITIONAL[0]}"
    elif [[ -n "$WORLD_ARG" || -n "$MAP_ARG" ]]; then
        echo "Error: do not mix a positional argument with --world and --map."
        usage
        exit 1
    else
        WORLD_ARG="${POSITIONAL[0]}"
        KEYWORD="${POSITIONAL[0]}"
        MAP_FROM_WORLD=1
    fi
elif [[ "${#POSITIONAL[@]}" -eq 2 ]]; then
    if [[ -n "$WORLD_ARG" || -n "$MAP_ARG" ]]; then
        echo "Error: do not mix two positional arguments with --world/--map."
        usage
        exit 1
    fi
    WORLD_ARG="${POSITIONAL[0]}"
    MAP_ARG="${POSITIONAL[1]}"
elif [[ "${#POSITIONAL[@]}" -gt 2 ]]; then
    echo "Error: too many positional arguments."
    usage
    exit 1
fi

# Source ROS 2 and the workspace before resolving package paths.
source /opt/ros/humble/setup.bash
source "$HOME/robot_ws/install/setup.bash"

load_worlds || exit 1
load_maps

# ---------------------------------------------------------------------------
# World selection
# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
# Map selection (independent of the world unless a single keyword was given)
# ---------------------------------------------------------------------------
MAP_FILE=""
if [[ -n "$MAP_ARG" ]]; then
    if ! MAP_FILE="$(resolve_map "$MAP_ARG")"; then
        echo "Map not found: $MAP_ARG"
        echo
        echo "Available maps in $MAP_DIR:"
        print_maps
        exit 1
    fi
elif [[ "$MAP_FROM_WORLD" -eq 1 ]]; then
    if ! MAP_FILE="$(find_map_for_world "$KEYWORD" "$WORLD_FILE")"; then
        echo "No map matches '$KEYWORD' (world: $(basename "$WORLD_FILE"))."
        echo "Pass the map explicitly, e.g.: $0 $KEYWORD <map name or number>"
        echo
        echo "Available maps in $MAP_DIR:"
        print_maps
        exit 1
    fi
else
    default_map="$(find_map_for_world "" "$WORLD_FILE" || true)"
    echo
    echo "Available maps:"
    print_maps
    echo
    if [[ -n "$default_map" ]]; then
        default_label="$(basename "$default_map" .yaml)"
    else
        default_label="navigation launch default"
    fi
    read -r -p "Select map by number or name (Enter for $default_label): " MAP_ARG
    if [[ -n "$MAP_ARG" ]]; then
        if ! MAP_FILE="$(resolve_map "$MAP_ARG")"; then
            echo "Map not found: $MAP_ARG"
            exit 1
        fi
    else
        MAP_FILE="$default_map"
    fi
fi

NAV_ARGS=()
if [[ -n "$MAP_FILE" ]]; then
    NAV_ARGS+=("map:=$MAP_FILE")
fi

# Cleanup previous ROS 2 / Gazebo processes after validating both selections.
echo "Cleaning up previous ROS2/Gazebo processes..."
"$SCRIPT_DIR/kill.sh"
sleep 2

# Create a unique log directory for this run.
BASE_LOG_DIR="$HOME/robot_ws/src/robot/logs"
mkdir -p "$BASE_LOG_DIR"
run_index=1
while [[ -d "$BASE_LOG_DIR/log$run_index" ]]; do
    run_index=$((run_index + 1))
done
RUN_DIR="$BASE_LOG_DIR/log$run_index"
mkdir -p "$RUN_DIR"

# Keep combined launcher logs and per-node ROS 2 logs.
ROS_RUN_LOG_DIR="$RUN_DIR/ros"
GAZEBO_NODE_LOG_DIR="$RUN_DIR/gazebo"
NAVIGATION_NODE_LOG_DIR="$RUN_DIR/navigation"
mkdir -p "$ROS_RUN_LOG_DIR" "$GAZEBO_NODE_LOG_DIR" "$NAVIGATION_NODE_LOG_DIR"

echo "Starting Gazebo with robot URDF and world: $WORLD_FILE"
ROS_LOG_DIR="$ROS_RUN_LOG_DIR" ros2 launch robot_gazebo gazebo.launch.py "world:=$WORLD_FILE" \
    > >(tee "$RUN_DIR/gazebo.log" | python3 "$SCRIPT_DIR/split_node_logs.py" "$GAZEBO_NODE_LOG_DIR") \
    2>&1 &
GAZEBO_PID=$!

sleep 10

echo "Starting Navigation with map: ${MAP_FILE:-launch-file default}"
ROS_LOG_DIR="$ROS_RUN_LOG_DIR" ros2 launch robot_navigation navigation.launch.py "${NAV_ARGS[@]}" \
    > >(tee "$RUN_DIR/navigation.log" | python3 "$SCRIPT_DIR/split_node_logs.py" "$NAVIGATION_NODE_LOG_DIR") \
    2>&1 &
NAV_PID=$!

echo
echo "========================================="
echo "System Started Successfully"
echo "========================================="
echo "Robot           : robot URDF"
echo "Gazebo world    : $WORLD_FILE"
echo "Nav2 map        : ${MAP_FILE:-default (from launch file)}"
echo "Gazebo PID      : $GAZEBO_PID"
echo "Navigation PID  : $NAV_PID"
echo "Logs saved in   : $RUN_DIR"
echo "Node logs       : $ROS_RUN_LOG_DIR"
echo "Gazebo nodes    : $GAZEBO_NODE_LOG_DIR"
echo "Nav2 nodes      : $NAVIGATION_NODE_LOG_DIR"
echo "========================================="