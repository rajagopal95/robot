#!/bin/bash
# Shared helpers for start.sh and mapping.sh. Source this file; do not run it.
# Needs ROS 2 + workspace already sourced before calling load_worlds.

MAP_DIR="${MAP_DIR:-$HOME/robot_ws/src/robot/robot_slam/maps}"

# ---------------------------------------------------------------------------
# Keyword aliases. Edit these when you add worlds/maps.
#   world_alias: short keyword typed by you -> real world file name
#   map_alias:   real world file name       -> map name to try for that world
# ---------------------------------------------------------------------------
world_alias() {
    case "$1" in
        warehouse)        echo "small_warehouse" ;;
        warehouse_noroof) echo "no_roof_small_warehouse" ;;
        *)                echo "$1" ;;
    esac
}

map_alias() {
    case "$1" in
        small_warehouse|no_roof_small_warehouse) echo "warehouse" ;;
        *)                                       echo "$1" ;;
    esac
}

# ---------------------------------------------------------------------------
# Loading
# ---------------------------------------------------------------------------
load_worlds() {
    if ! GAZEBO_PREFIX="$(ros2 pkg prefix robot_gazebo 2>/dev/null)"; then
        echo "Error: ROS 2 package 'robot_gazebo' was not found. Build and source robot_ws first."
        return 1
    fi
    WORLD_DIR="$GAZEBO_PREFIX/share/robot_gazebo/worlds"
    if [[ ! -d "$WORLD_DIR" ]]; then
        echo "Error: Gazebo worlds directory not found: $WORLD_DIR"
        return 1
    fi
    mapfile -d '' -t WORLD_FILES < <(
        find "$WORLD_DIR" -maxdepth 1 -type f \( -name '*.world' -o -name '*.sdf' \) -print0 | sort -z
    )
}

load_maps() {
    MAP_FILES=()
    if [[ -d "$MAP_DIR" ]]; then
        mapfile -d '' -t MAP_FILES < <(
            find "$MAP_DIR" -maxdepth 1 -type f -name '*.yaml' -print0 | sort -z
        )
    fi
}

# ---------------------------------------------------------------------------
# Listing
# ---------------------------------------------------------------------------
print_worlds() {
    local i
    if [[ "${#WORLD_FILES[@]}" -eq 0 ]]; then
        echo "  (no .world or .sdf files found in $WORLD_DIR)"
        return
    fi
    for i in "${!WORLD_FILES[@]}"; do
        echo "  $((i + 1))) $(basename "${WORLD_FILES[$i]}")"
    done
}

print_maps() {
    local i
    if [[ "${#MAP_FILES[@]}" -eq 0 ]]; then
        echo "  (no .yaml maps found in $MAP_DIR)"
        return
    fi
    for i in "${!MAP_FILES[@]}"; do
        echo "  $((i + 1))) $(basename "${MAP_FILES[$i]}" .yaml)"
    done
}

# ---------------------------------------------------------------------------
# Resolving: each prints the absolute path and returns 0, or returns 1.
# Accepts a number (from the list), a name/keyword, or a file path.
# ---------------------------------------------------------------------------
resolve_world() {
    local value="$1" candidate extension index

    if [[ "$value" =~ ^[0-9]+$ ]]; then
        index=$((10#$value - 1))
        if (( index < 0 || index >= ${#WORLD_FILES[@]} )); then
            return 1
        fi
        realpath "${WORLD_FILES[$index]}"
        return 0
    fi

    if [[ -f "$value" ]]; then
        realpath "$value"
        return 0
    fi

    value="$(world_alias "$value")"

    candidate="$WORLD_DIR/$value"
    if [[ -f "$candidate" ]]; then
        realpath "$candidate"
        return 0
    fi

    if [[ "$value" != *.world && "$value" != *.sdf ]]; then
        for extension in world sdf; do
            candidate="$WORLD_DIR/$value.$extension"
            if [[ -f "$candidate" ]]; then
                realpath "$candidate"
                return 0
            fi
        done
    fi
    return 1
}

resolve_map() {
    local value="$1" candidate index

    if [[ "$value" =~ ^[0-9]+$ ]]; then
        index=$((10#$value - 1))
        if (( index < 0 || index >= ${#MAP_FILES[@]} )); then
            return 1
        fi
        realpath "${MAP_FILES[$index]}"
        return 0
    fi

    if [[ -f "$value" ]]; then
        realpath "$value"
        return 0
    fi

    candidate="$MAP_DIR/${value%.yaml}.yaml"
    if [[ -f "$candidate" ]]; then
        realpath "$candidate"
        return 0
    fi
    return 1
}

# Find the map that belongs to a world.
# Usage: find_map_for_world <keyword-or-empty> <resolved-world-file>
# Tries: the keyword, the world file name, then the map_alias of that name.
find_map_for_world() {
    local keyword="$1" world_file="$2" world_name name
    world_name="$(basename "${world_file%.*}")"
    for name in "$keyword" "$world_name" "$(map_alias "$world_name")"; do
        [[ -n "$name" ]] || continue
        name="$(basename "${name%.*}")"
        [[ "$name" =~ ^[0-9]+$ ]] && continue
        if [[ -f "$MAP_DIR/$name.yaml" ]]; then
            realpath "$MAP_DIR/$name.yaml"
            return 0
        fi
    done
    return 1
}

# Interactive world picker. Sets WORLD_ARG (name or number typed by the user).
prompt_world() {
    local default_world="" world_name i
    echo "Available Gazebo worlds:"
    print_worlds
    if [[ "${#WORLD_FILES[@]}" -eq 0 ]]; then
        return 1
    fi
    for i in "${!WORLD_FILES[@]}"; do
        world_name="$(basename "${WORLD_FILES[$i]}")"
        if [[ "$world_name" == "hospital.world" ]]; then
            default_world="$world_name"
        fi
    done
    [[ -n "$default_world" ]] || default_world="$(basename "${WORLD_FILES[0]}")"
    echo
    read -r -p "Select world by number or name (Enter for $default_world): " WORLD_ARG
    [[ -n "$WORLD_ARG" ]] || WORLD_ARG="$default_world"
}
