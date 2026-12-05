# Shared configuration check for discovery-candidate replay scripts.
require_discovery_sim_pair() {
    local role sim cfg
    for role in normal shim; do
        case "$role" in normal) sim=$1 ;; shim) sim=$2 ;; esac
        cfg="$(dirname "$sim")/sim.cfg"
        if ! [[ -x $sim && -r $cfg ]] ||
           ! grep -Eq '(^| )-DSVCPU_EXPERIMENTAL_RVA23_DISCOVERY=1( |$)' "$cfg" ||
           ! grep -Eq '(^| )-DSVCPU_CACHE_BLOCK_BYTES=64( |$)' "$cfg"; then
            echo "$role simulator must use the 64-byte discovery configuration: $sim" >&2
            return 1
        fi
        # Any definition enables this RTL `ifdef, irrespective of its value.
        if grep -Eq '(^| )-DSVCPU_RAM_LATENCY_SHIM(=[^[:space:]]+)?( |$)' "$cfg"; then
            if [[ $role != shim ]]; then
                echo "Normal simulator unexpectedly includes the RAM delay shim: $sim" >&2
                return 1
            fi
        elif [[ $role != normal ]]; then
            echo "Delay simulator has no RAM delay shim: $sim" >&2
            return 1
        fi
    done
}
