package de.robv.android.xposed.callbacks;

import android.content.pm.ApplicationInfo;

/** api-82：LoadPackageParam 的公开字段（运行期由 LSPosed 提供真实类）。 */
public final class XC_LoadPackage {
    private XC_LoadPackage() {}
    public static final class LoadPackageParam {
        public String packageName;
        public String processName;
        public ClassLoader classLoader;
        public ApplicationInfo appInfo;
        public boolean isFirstApplication;
    }
}
