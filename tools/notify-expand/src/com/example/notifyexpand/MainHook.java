package com.example.notifyexpand;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.callbacks.XC_LoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.XposedHelpers;

/**
 * 强制展开 SystemUI 通知行。
 * 目标：Android 13 / MIUI，类 com.android.systemui.statusbar.notification.row.ExpandableNotificationRow
 */
public class MainHook implements IXposedHookLoadPackage {

    @Override
    public void handleLoadPackage(XC_LoadPackage.LoadPackageParam lpparam) throws Throwable {
        if (!"com.android.systemui".equals(lpparam.packageName)) {
            return;
        }
        XposedBridge.log("NotifyExpand: loaded in SystemUI");
        try {
            Class<?> rowClass = XposedHelpers.findClass(
                    "com.android.systemui.statusbar.notification.row.ExpandableNotificationRow",
                    lpparam.classLoader);
            XposedBridge.log("NotifyExpand: found " + rowClass.getName());

            // 系统展开状态强制 true
            XposedBridge.hookAllMethods(rowClass, "setSystemExpanded", new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    if (param.args != null && param.args.length > 0) {
                        param.args[0] = Boolean.TRUE;
                    }
                }
            });

            // 用户展开状态强制 true
            XposedBridge.hookAllMethods(rowClass, "setUserExpanded", new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    if (param.args != null && param.args.length > 0) {
                        param.args[0] = Boolean.TRUE;
                    }
                }
            });

            XposedBridge.log("NotifyExpand: hooks installed");
        } catch (Throwable t) {
            XposedBridge.log("NotifyExpand: failed to install hooks");
            XposedBridge.log(t);
        }
    }
}
