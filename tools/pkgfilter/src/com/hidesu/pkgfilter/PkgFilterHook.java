package com.hidesu.pkgfilter;

import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager.NameNotFoundException;
import android.content.pm.ResolveInfo;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.callbacks.XC_LoadPackage.LoadPackageParam;

/**
 * HideSU 包过滤模块：只对 com.chunqiunativecheck 生效。
 *
 * 目标：让 PackageManager 侧看不到 4 个风险包（春秋「风险应用」项的数据源）：
 *   com.resukisu.resukisu / org.frknkrc44.hma_oss / org.lsposed.manager / xzr.hkf
 * 额外把本模块自身（com.hidesu.pkgfilter）也隐藏，避免"装了 Xposed 模块"本身成为新风险项。
 *
 * 约束：只过滤这些包名，其余一律原样透传（防止过度拦截被一致性检测抓到）。
 */
public class PkgFilterHook implements IXposedHookLoadPackage {

    private static final String TARGET_PKG = "com.chunqiunativecheck";

    /** 黑名单：4 个风险包 + 本模块自身（防御性，避免模块 APK 被列为风险应用）。 */
    private static final Set<String> HIDDEN = new HashSet<>(Arrays.asList(
            "com.resukisu.resukisu",
            "org.frknkrc44.hma_oss",
            "org.lsposed.manager",
            "xzr.hkf",
            "com.hidesu.pkgfilter"
    ));

    private static final String TAG = "[hsu-pkgfilter] ";

    @Override
    public void handleLoadPackage(LoadPackageParam lp) {
        if (lp == null || !TARGET_PKG.equals(lp.packageName)) return;

        Class<?> apm;
        try {
            apm = Class.forName("android.app.ApplicationPackageManager", false, lp.classLoader);
        } catch (Throwable t) {
            XposedBridge.log(TAG + "load ApplicationPackageManager failed: " + t);
            return;
        }

        hook(apm, "getPackageInfo", new XC_MethodHook() {
            @Override
            protected void beforeHookedMethod(MethodHookParam param) {
                Object a0 = (param.args != null && param.args.length > 0) ? param.args[0] : null;
                if (a0 instanceof String && HIDDEN.contains(a0)) {
                    param.setThrowable(new NameNotFoundException((String) a0));
                }
            }
        });

        hook(apm, "getInstalledPackages", filterListHook());
        hook(apm, "getInstalledApplications", filterListHook());
        hook(apm, "queryIntentActivities", filterListHook());

        hook(apm, "resolveActivity", new XC_MethodHook() {
            @Override
            protected void afterHookedMethod(MethodHookParam param) {
                String pkg = pkgOf(param.getResult());
                if (pkg != null && HIDDEN.contains(pkg)) param.setResult(null);
            }
        });

        XposedBridge.log(TAG + "hooks installed for " + lp.packageName
                + " process=" + lp.processName);
    }

    private static XC_MethodHook filterListHook() {
        return new XC_MethodHook() {
            @Override
            protected void afterHookedMethod(MethodHookParam param) {
                Object res = param.getResult();
                if (!(res instanceof List)) return;
                List<?> in = (List<?>) res;
                ArrayList<Object> out = new ArrayList<>(in.size());
                boolean changed = false;
                for (Object o : in) {
                    String pkg = pkgOf(o);
                    if (pkg != null && HIDDEN.contains(pkg)) {
                        changed = true;
                        continue;
                    }
                    out.add(o);
                }
                if (changed) param.setResult(out);
            }
        };
    }

    private static String pkgOf(Object o) {
        if (o instanceof PackageInfo) return ((PackageInfo) o).packageName;
        if (o instanceof ApplicationInfo) return ((ApplicationInfo) o).packageName;
        if (o instanceof ResolveInfo) {
            ResolveInfo ri = (ResolveInfo) o;
            if (ri.activityInfo != null) return ri.activityInfo.packageName;
            if (ri.serviceInfo != null) return ri.serviceInfo.packageName;
            if (ri.providerInfo != null) return ri.providerInfo.packageName;
        }
        return null;
    }

    private static void hook(Class<?> c, String name, XC_MethodHook cb) {
        try {
            XposedBridge.hookAllMethods(c, name, cb);
        } catch (Throwable t) {
            XposedBridge.log(TAG + "hook " + name + " failed: " + t);
        }
    }
}
