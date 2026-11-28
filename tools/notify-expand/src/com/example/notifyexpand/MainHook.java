package com.example.notifyexpand;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.XposedHelpers;
import de.robv.android.xposed.callbacks.XC_LoadPackage;

/**
 * 强制展开 SystemUI 通知行（Android 13 / MIUI）。
 * 思路：把 setSystemExpanded / setUserExpanded / setExpanded / setGroupExpanded
 * 的布尔参数一律改成 true，行挂载后再补一次 setExpanded(true)。
 */
public class MainHook implements IXposedHookLoadPackage {

    private static final String ROW =
            "com.android.systemui.statusbar.notification.row.ExpandableNotificationRow";

    @Override
    public void handleLoadPackage(XC_LoadPackage.LoadPackageParam lpparam) throws Throwable {
        if (!"com.android.systemui".equals(lpparam.packageName)) {
            return;
        }
        XposedBridge.log("NotifyExpand: loaded in SystemUI");
        try {
            Class<?> row = XposedHelpers.findClass(ROW, lpparam.classLoader);
            XposedBridge.log("NotifyExpand: found " + row.getName());

            forceTrue(row, "setSystemExpanded");
            forceTrue(row, "setUserExpanded");
            forceTrue(row, "setExpanded");
            forceTrue(row, "setGroupExpanded");
            forceTrue(row, "setExpandable");

            // 绑定后强制展开
            XposedBridge.hookAllMethods(row, "bind", new XC_MethodHook() {
                @Override
                protected void afterHookedMethod(MethodHookParam param) {
                    try {
                        XposedHelpers.callMethod(param.thisObject, "setExpanded", true);
                    } catch (Throwable ignore) {
                    }
                }
            });

            // 布局更新后强制展开
            try {
                Class<?> stack = XposedHelpers.findClass(
                        "com.android.systemui.statusbar.notification.stack.NotificationStackScrollLayout",
                        lpparam.classLoader);
                XposedBridge.log("NotifyExpand: found stack " + stack.getName());
                XposedBridge.hookAllMethods(stack, "updateChild", new XC_MethodHook() {
                    @Override
                    protected void afterHookedMethod(MethodHookParam param) {
                        if (param.args != null && param.args.length > 0) {
                            try {
                                XposedHelpers.callMethod(param.args[0], "setExpanded", true);
                            } catch (Throwable ignore) {
                            }
                        }
                    }
                });
            } catch (Throwable t) {
                XposedBridge.log("NotifyExpand: stack hook failed: " + t);
            }

            XposedBridge.log("NotifyExpand: hooks installed");
        } catch (Throwable t) {
            XposedBridge.log("NotifyExpand: failed");
            XposedBridge.log(t);
        }
    }

    /** 把指定方法的第一个 boolean 参数强制改成 true */
    private static void forceTrue(Class<?> clazz, String method) {
        try {
            XposedBridge.hookAllMethods(clazz, method, new XC_MethodHook() {
                @Override
                protected void beforeHookedMethod(MethodHookParam param) {
                    if (param.args != null && param.args.length > 0
                            && param.args[0] instanceof Boolean) {
                        if (Boolean.FALSE.equals(param.args[0])) {
                            XposedBridge.log("NotifyExpand: " + clazz.getSimpleName()
                                    + "." + method + " false->true");
                        }
                        param.args[0] = Boolean.TRUE;
                    }
                }
            });
        } catch (Throwable t) {
            XposedBridge.log("NotifyExpand: hook " + method + " failed: " + t);
        }
    }
}
