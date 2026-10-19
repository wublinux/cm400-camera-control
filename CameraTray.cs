using System;
using System.Runtime.InteropServices;

namespace Cm400Research
{
    public static class TrayNative
    {
        [DllImport("user32.dll", ExactSpelling=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool DestroyIcon(IntPtr icon);
    }
}
