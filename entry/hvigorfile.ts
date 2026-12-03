import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { HvigorNode, HvigorPlugin } from '@ohos/hvigor';
import { hapTasks, OhosHapContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';

const filterDiagnosticPages: HvigorPlugin = {
  pluginId: 'com.hy.player.filterDiagnosticPages',
  apply(node: HvigorNode): void {
    node.afterNodeEvaluate((): void => {
      const context: OhosHapContext = node.getContext(OhosPluginId.OHOS_HAP_PLUGIN);
      if (context.getBuildMode() !== 'release') {
        return;
      }
      const pageProfile = join(node.getNodePath(), 'src/main/resources/base/profile/main_pages.json');
      const pages: string[] = JSON.parse(readFileSync(pageProfile, 'utf8')).src;
      const profile = context.getBuildProfileOpt();
      profile.targets = profile.targets.map((target) => {
        const targetPages = target.source?.pages ?? pages;
        return {
          ...target,
          source: {
            ...target.source,
            pages: targetPages.filter((page) => page !== 'pages/ProbePage' && page !== 'pages/SurfaceLeasePage')
          }
        };
      });
      context.setBuildProfileOpt(profile);
    });
  }
};

export default {
  system: hapTasks, /* Built-in plugin of Hvigor. It cannot be modified. */
  plugins: [filterDiagnosticPages]
};
