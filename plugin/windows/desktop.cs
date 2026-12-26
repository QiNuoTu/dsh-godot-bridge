// Launch the game's real executable on a new, non-input Win32 desktop.
// The desktop never becomes the user's input desktop. Only our private job
// owns the child. Closing the launcher or losing Node closes the job handle.
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static class TestDesktop {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct StartupInfoEx {
        public int size;
        public string reserved, desktop, title;
        public uint x, y, width, height, charsX, charsY, fill, flags;
        public ushort show, reservedSize;
        public IntPtr reservedBytes, input, output, error, attributes;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct ProcessInfo {
        public IntPtr process, thread;
        public uint pid, tid;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct BasicLimits {
        public long processTime, jobTime;
        public uint flags;
        public UIntPtr minSet, maxSet;
        public uint active;
        public UIntPtr affinity;
        public uint priorityClass, schedulingClass;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Limits {
        public BasicLimits basic;
        public ulong reads, writes, other, readBytes, writeBytes, otherBytes;
        public UIntPtr processMemory, jobMemory, peakProcess, peakJob;
    }

    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern IntPtr OpenWindowStationW(string name, bool inherit, uint access);
    [DllImport("user32.dll")] static extern bool CloseWindowStation(IntPtr station);
    [DllImport("user32.dll", SetLastError=true)] static extern IntPtr GetProcessWindowStation();
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool GetUserObjectInformationW(IntPtr handle, int index, StringBuilder name, int length, out int needed);

    // Do not request WINSTA_WRITEATTRIBUTES (ClipCursor / SetCursorPos) or
    // WINSTA_EXITWINDOWS. No change to the station ACL or other processes.
    const uint StationAccess = 0x00020000 | 0x032F; // READ_CONTROL + selected station rights
    const uint DesktopAccess = 0x00020000 | 0x00FF; // No DESKTOP_SWITCHDESKTOP. Keep GL driver hooks.
    const string Kernel = "kernel32.dll";
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern IntPtr CreateDesktopW(string name, IntPtr device, IntPtr mode, uint flags, uint access, IntPtr security);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
    [DllImport(Kernel, SetLastError=true)] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport(Kernel, SetLastError=true)] static extern IntPtr CreateJobObjectW(IntPtr security, IntPtr name);
    [DllImport(Kernel, SetLastError=true)] static extern bool SetInformationJobObject(IntPtr job, int type, ref Limits value, int length);
    [DllImport(Kernel, SetLastError=true)] static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
    [DllImport(Kernel, SetLastError=true)] static extern bool UpdateProcThreadAttribute(IntPtr list, int flags, IntPtr key, IntPtr value, IntPtr size, IntPtr previous, IntPtr bytes);
    [DllImport(Kernel)] static extern void DeleteProcThreadAttributeList(IntPtr list);
    [DllImport(Kernel, SetLastError=true)] static extern IntPtr GetStdHandle(int standard);
    [DllImport(Kernel, SetLastError=true)] static extern bool SetHandleInformation(IntPtr handle, uint mask, uint flags);
    [DllImport(Kernel, CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool CreateProcessW(string exe, StringBuilder command, IntPtr processSecurity, IntPtr threadSecurity,
        bool inherit, uint flags, IntPtr environment, string cwd, ref StartupInfoEx startup, out ProcessInfo process);
    [DllImport(Kernel, SetLastError=true)] static extern uint WaitForMultipleObjects(uint count, IntPtr[] handles, bool all, uint timeout);
    [DllImport(Kernel, SetLastError=true)] static extern bool GetExitCodeProcess(IntPtr h, out int code);
    [DllImport(Kernel)] static extern bool CloseHandle(IntPtr h);

    static readonly IntPtr None = IntPtr.Zero;
    static void Check(bool ok, string operation) {
        if (ok) return;
        int error = Marshal.GetLastWin32Error();
        throw new Win32Exception(error, operation + " failed: " + new Win32Exception(error).Message);
    }
    static IntPtr Pipe(int id) {
        IntPtr h = GetStdHandle(id);
        Check(SetHandleInformation(h, 1, 1), "Inherit log pipe");
        return h;
    }

    public static int RunWithCursorGuard(uint ownerId, string exe, string command, string ticket) {
        string name = "GodotTCP-" + Guid.Parse(ticket).ToString("N");
        IntPtr station = None, handles = None, owner = None, desk = None, job = None, list = None, pointer = None;
        ProcessInfo game = new ProcessInfo();
        bool initialized = false;
        try {
            owner = OpenProcess(0x00100000, false, ownerId); // SYNCHRONIZE only
            Check(owner != None, "Open MCP owner for wait");
            // A desktop name alone lets Windows reopen the station with
            // MAXIMUM_ALLOWED. Pass one restricted station handle instead.
            var current = new StringBuilder(64);
            int needed;
            Check(GetUserObjectInformationW(GetProcessWindowStation(), 2, current, current.Capacity * 2, out needed),
                "Identify window station");
            if (!String.Equals(current.ToString(), "WinSta0", StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Background rendering requires an interactive Windows session");
            station = OpenWindowStationW(current.ToString(), true, StationAccess);
            Check(station != None, "Open cursor-restricted window station");
            desk = CreateDesktopW(name, None, None, 0, DesktopAccess, None);
            Check(desk != None, "Create isolated test desktop");
            Check(SetHandleInformation(desk, 1, 1), "Inherit isolated desktop");
            job = CreateJobObjectW(None, None);
            Check(job != None, "Create game job");
            Limits limits = new Limits();
            limits.basic.flags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            Check(SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(limits)), "Set game lifetime");

            // Attach on creation, so even a launcher abort cannot orphan a process.
            IntPtr size = None;
            InitializeProcThreadAttributeList(None, 2, 0, ref size);
            Check(size != None, "Size startup attributes");
            list = Marshal.AllocHGlobal(size);
            initialized = InitializeProcThreadAttributeList(list, 2, 0, ref size);
            Check(initialized, "Initialize startup attributes");
            pointer = Marshal.AllocHGlobal(IntPtr.Size);
            Marshal.WriteIntPtr(pointer, job);
            Check(UpdateProcThreadAttribute(list, 0, new IntPtr(0x2000D), pointer, new IntPtr(IntPtr.Size), None, None), "Assign game job");

            StartupInfoEx startup = new StartupInfoEx();
            startup.size = Marshal.SizeOf(startup);
            // Empty selects the inherited handles. NULL copies the launcher's
            // desktop string, which can select the user's default desktop.
            startup.desktop = "";
            startup.flags = 0x100; // STARTF_USESTDHANDLES
            startup.input = Pipe(-10);
            startup.output = Pipe(-11);
            startup.error = Pipe(-12);
            startup.attributes = list;

            // PROC_THREAD_ATTRIBUTE_HANDLE_LIST prevents ambiguity if another
            // station or desktop handle in the helper is also inheritable.
            IntPtr[] inherited = { station, desk, startup.input, startup.output, startup.error };
            int length = IntPtr.Size * inherited.Length;
            handles = Marshal.AllocHGlobal(length);
            Marshal.Copy(inherited, 0, handles, inherited.Length);
            Check(UpdateProcThreadAttribute(list, 0, new IntPtr(0x20002), handles, new IntPtr(length), None, None), "Restrict game handles");
            Check(CreateProcessW(exe, new StringBuilder(command), None, None, true, 0x08080000,
                None, null, ref startup, out game), "Start isolated game");
            Console.WriteLine("GODOTTCP_HOST " + ticket + " " + game.pid);
            Console.Out.Flush();
            uint completed = WaitForMultipleObjects(2, new IntPtr[] {game.process, owner}, false, 0xffffffff);
            if (completed == 1) return 2;
            Check(completed == 0, "Wait for game");
            int code;
            Check(GetExitCodeProcess(game.process, out code), "Read game exit");
            return code;
        } finally {
            if (job != None) CloseHandle(job);
            if (game.thread != None) CloseHandle(game.thread);
            if (game.process != None) CloseHandle(game.process);
            if (initialized) DeleteProcThreadAttributeList(list);
            if (pointer != None) Marshal.FreeHGlobal(pointer);
            if (list != None) Marshal.FreeHGlobal(list);
            if (desk != None) CloseDesktop(desk);
            if (station != None) CloseWindowStation(station);
            if (handles != None) Marshal.FreeHGlobal(handles);
            if (owner != None) CloseHandle(owner);
        }
    }
}
