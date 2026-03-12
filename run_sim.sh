#!/bin/bash
# ============================================================
# run_sim.sh — NoC Simulation Runner
# ============================================================
# Usage:
#   ./scripts/run_sim.sh [router|mesh] [verilator|modelsim|vcs]
#
# Examples:
#   ./scripts/run_sim.sh router verilator
#   ./scripts/run_sim.sh mesh   modelsim
# ============================================================

set -e

# -------------------------------------------------------
# Configuration
# -------------------------------------------------------
TARGET=${1:-mesh}        # router | mesh
TOOL=${2:-verilator}     # verilator | modelsim | vcs

PROJ_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RTL_DIR="${PROJ_ROOT}/rtl"
TB_DIR="${PROJ_ROOT}/tb"
BUILD_DIR="${PROJ_ROOT}/build"
WAVE_DIR="${PROJ_ROOT}/waves"

mkdir -p "${BUILD_DIR}" "${WAVE_DIR}"

echo "============================================"
echo "  NoC Simulation Runner"
echo "  Target : ${TARGET}"
echo "  Tool   : ${TOOL}"
echo "  Root   : ${PROJ_ROOT}"
echo "============================================"

# -------------------------------------------------------
# RTL source files (compile order matters)
# -------------------------------------------------------
RTL_SRCS=(
    "${RTL_DIR}/noc_pkg.sv"
    "${RTL_DIR}/fifo.sv"
    "${RTL_DIR}/routing_unit.sv"
    "${RTL_DIR}/arbiter.sv"
    "${RTL_DIR}/crossbar.sv"
    "${RTL_DIR}/vc_allocator.sv"
    "${RTL_DIR}/router.sv"
    "${RTL_DIR}/mesh_network.sv"
)

# -------------------------------------------------------
# Select testbench
# -------------------------------------------------------
if [ "${TARGET}" == "router" ]; then
    TB_TOP="tb_router"
    TB_FILE="${TB_DIR}/tb_router.sv"
    VCD_FILE="${WAVE_DIR}/tb_router.vcd"
else
    TB_TOP="tb_mesh"
    TB_FILE="${TB_DIR}/tb_mesh.sv"
    TB_AUX=(
        "${TB_DIR}/traffic_gen.sv"
        "${TB_DIR}/monitor.sv"
        "${TB_DIR}/scoreboard.sv"
    )
    VCD_FILE="${WAVE_DIR}/tb_mesh.vcd"
fi

# -------------------------------------------------------
# VERILATOR flow
# -------------------------------------------------------
run_verilator() {
    echo "[Verilator] Compiling..."
    cd "${BUILD_DIR}"

    VERILATOR_FLAGS=(
        --cc --exe --build
        --sv
        -Wall
        --top-module "${TB_TOP}"
        --Mdir "${BUILD_DIR}/obj_dir_${TB_TOP}"
        -CFLAGS "-O2"
        --timescale-override "1ns/1ps"
        --trace           # enable VCD waveform
    )

    if [ "${TARGET}" == "mesh" ]; then
        verilator "${VERILATOR_FLAGS[@]}" \
            "${RTL_SRCS[@]}" \
            "${TB_AUX[@]}" \
            "${TB_FILE}"
    else
        verilator "${VERILATOR_FLAGS[@]}" \
            "${RTL_SRCS[@]}" \
            "${TB_FILE}"
    fi

    echo "[Verilator] Running simulation..."
    "${BUILD_DIR}/obj_dir_${TB_TOP}/V${TB_TOP}"

    if [ -f "${BUILD_DIR}/${TB_TOP}.vcd" ]; then
        mv "${BUILD_DIR}/${TB_TOP}.vcd" "${VCD_FILE}"
        echo "[Verilator] Waveform saved: ${VCD_FILE}"
    fi

    echo "[Verilator] Done."
}

# -------------------------------------------------------
# MODELSIM / QuestaSim flow
# -------------------------------------------------------
run_modelsim() {
    echo "[ModelSim] Compiling..."
    cd "${BUILD_DIR}"

    # Create work library
    vlib work
    vmap work work

    # Compile RTL
    for f in "${RTL_SRCS[@]}"; do
        vlog -sv "${f}" || { echo "Compile error: ${f}"; exit 1; }
    done

    # Compile TB files
    if [ "${TARGET}" == "mesh" ]; then
        for f in "${TB_AUX[@]}"; do
            vlog -sv "${f}" || { echo "Compile error: ${f}"; exit 1; }
        done
    fi
    vlog -sv "${TB_FILE}" || { echo "Compile error: ${TB_FILE}"; exit 1; }

    echo "[ModelSim] Running simulation..."
    vsim -c "${TB_TOP}" \
         -do "log -r /*; run -all; quit -f" \
         -wlf "${WAVE_DIR}/${TB_TOP}.wlf" \
         | tee "${BUILD_DIR}/sim_log_${TB_TOP}.txt"

    echo "[ModelSim] Done. Log: ${BUILD_DIR}/sim_log_${TB_TOP}.txt"
}

# -------------------------------------------------------
# VCS flow (Synopsys)
# -------------------------------------------------------
run_vcs() {
    echo "[VCS] Compiling..."
    cd "${BUILD_DIR}"

    VCS_FLAGS=(
        -full64
        -sverilog
        -timescale=1ns/1ps
        +define+SIMULATION
        -o "${BUILD_DIR}/simv_${TB_TOP}"
        +vcs+lic+wait
    )

    vcs "${VCS_FLAGS[@]}" \
        "${RTL_SRCS[@]}" \
        "${TB_AUX[@]-}" \
        "${TB_FILE}"

    echo "[VCS] Running simulation..."
    "${BUILD_DIR}/simv_${TB_TOP}" \
        +vcs+dumpvars="${VCD_FILE}" \
        | tee "${BUILD_DIR}/sim_log_${TB_TOP}.txt"

    echo "[VCS] Done. Log: ${BUILD_DIR}/sim_log_${TB_TOP}.txt"
}

# -------------------------------------------------------
# Dispatch
# -------------------------------------------------------
case "${TOOL}" in
    verilator) run_verilator ;;
    modelsim)  run_modelsim  ;;
    vcs)       run_vcs       ;;
    *)
        echo "Unknown tool '${TOOL}'. Choose: verilator | modelsim | vcs"
        exit 1
        ;;
esac

echo ""
echo "============================================"
echo "  Simulation finished."
echo "  To view waveforms:"
echo "    gtkwave ${VCD_FILE} &"
echo "============================================"
