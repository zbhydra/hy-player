import BuildProfile from 'entry/BuildProfile';

const buildMode: string = BuildProfile.BUILD_MODE_NAME;
export const DEBUG_DIAGNOSTICS_ENABLED: boolean = buildMode === 'debug';
