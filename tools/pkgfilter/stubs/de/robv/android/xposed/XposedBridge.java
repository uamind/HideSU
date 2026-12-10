package de.robv.android.xposed;

/** api-82：仅声明模块用到的静态入口（运行期由 LSPosed 提供真实实现）。 */
public final class XposedBridge {
    private XposedBridge() {}
    public static void log(String text) {}
    public static void log(Throwable t) {}
    // 注意：api-82 的真实返回类型是 java.util.Set<XC_MethodHook.Unhook>，
    // 返回类型属于方法描述符的一部分，写错会 NoSuchMethodError（已踩）。
    public static java.util.Set<?> hookAllMethods(Class<?> hookClass, String methodName, XC_MethodHook callback) {
        return null;
    }
}
