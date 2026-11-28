"""Workload metadata for the general-behavior IPC benchmark suite."""

WORKLOADS = {
    "program9": {
        "category": "tight_integer_loop",
        "working_set_bytes": 0,
    },
    "program10": {
        "category": "l1_load_use_anchor",
        "working_set_bytes": 64,
    },
    "program11": {
        "category": "independent_integer_anchor",
        "working_set_bytes": 0,
    },
    "mixed_integer": {
        "category": "mixed_integer_dependencies",
        "working_set_bytes": 0,
    },
    "mixed_m": {
        "category": "multiply_mac_divide",
        "working_set_bytes": 0,
    },
    "branch_patterns": {
        "category": "biased_alternating_nested_branches",
        "working_set_bytes": 0,
    },
    "mixed_compute_memory": {
        "category": "mixed_compute_load_store_l1",
        "working_set_bytes": 16 * 1024,
    },
    "l1_locality": {
        "category": "l1_resident_load_store",
        "working_set_bytes": 16 * 1024,
    },
    "l2_locality": {
        "category": "l2_resident_load_store",
        "working_set_bytes": 128 * 1024,
    },
    "dram_stream": {
        "category": "sequential_stream_beyond_l2",
        "working_set_bytes": 512 * 1024,
    },
    "pointer_chase": {
        "category": "dependent_pointer_chase_beyond_l2",
        "working_set_bytes": 512 * 1024,
    },
}

ANCHOR_PROGRAMS = ("program9", "program10", "program11")
