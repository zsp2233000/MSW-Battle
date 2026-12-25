"use strict";

const fs = require("fs");
const path = require("path");

const PROBES = {
    deployment: "test_battle_deployment_client_runtime_probe.lua",
    skills: "test_battle_skills_client_runtime_probe.lua",
    rounds: "test_battle_rounds_client_runtime_probe.lua",
    loadouts: "test_battle_skill_loadout_client_runtime_probe.lua",
    realtime: "test_battle_realtime_client_runtime_probe.lua",
};

function composeProbe(name, options = {}) {
    const probeFile = PROBES[name];
    if (!probeFile) {
        throw new Error(`Unknown testbattle probe "${name}". Expected one of: ${Object.keys(PROBES).join(", ")}`);
    }
    const helper = fs.readFileSync(path.join(__dirname, "test_battle_deployment_helper.lua"), "utf8").replace(/\r\n/g, "\n");
    let probe = fs.readFileSync(path.join(__dirname, probeFile), "utf8").replace(/\r\n/g, "\n");
    if (options.step) {
        probe = probe.replace(/local STEP = '[^']*'/, `local STEP = '${options.step}'`);
    }
    if (options.useKeys === true) {
        probe = probe.replace(/local USE_KEYS = false/, "local USE_KEYS = true");
    }
    return `${helper}\n\n${probe}`;
}

if (require.main === module) {
    const [, , name, ...flags] = process.argv;
    if (!name) {
        console.error("Usage: node tests/test_battle_probe.cjs <deployment|skills|rounds|loadouts|realtime> [--step=ENTER|INPUT|BATTLE|CUSTOM|EMPTY|ROUND1|ROUND2_3] [--use-keys]");
        process.exit(1);
    }
    const options = {};
    for (const flag of flags) {
        if (flag.startsWith("--step=")) options.step = flag.slice("--step=".length);
        else if (flag === "--use-keys") options.useKeys = true;
        else throw new Error(`Unknown option: ${flag}`);
    }
    process.stdout.write(composeProbe(name, options));
}

module.exports = { PROBES, composeProbe };
