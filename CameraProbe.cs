using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;

namespace Cm400Research
{
    [ComImport, Guid("29840822-5B84-11D0-BD3B-00A0C911CE86"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDeviceEnum
    {
        [PreserveSig] int CreateClassEnumerator(ref Guid category, out IEnumMoniker enumerator, int flags);
    }

    [ComImport, Guid("55272A00-42CB-11CE-8135-00AA004BB851"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyBag
    {
        [PreserveSig] int Read([MarshalAs(UnmanagedType.LPWStr)] string name, [MarshalAs(UnmanagedType.Struct)] out object value, IntPtr error);
        [PreserveSig] int Write([MarshalAs(UnmanagedType.LPWStr)] string name, ref object value);
    }

    [ComImport, Guid("720D4AC0-7533-11D0-A5D6-28DB04C10000"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IKsTopologyInfo
    {
        [PreserveSig] int GetNumCategories(out uint count);
        [PreserveSig] int GetCategory(uint index, out Guid category);
        [PreserveSig] int GetNumConnections(out uint count);
        [PreserveSig] int GetConnectionInfo(uint index, IntPtr info);
        [PreserveSig] int GetNodeName(uint node, IntPtr name, uint size, out uint length);
        [PreserveSig] int GetNumNodes(out uint count);
        [PreserveSig] int GetNodeType(uint node, out Guid type);
        [PreserveSig] int CreateNodeInstance(uint node, ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object instance);
    }

    [ComImport, Guid("28F54685-06FD-11D2-B27A-00A0C9223196"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IKsControl
    {
        [PreserveSig] int KsProperty(IntPtr property, uint propertyLength, IntPtr data, uint dataLength, out uint returned);
        [PreserveSig] int KsMethod(IntPtr method, uint methodLength, IntPtr data, uint dataLength, out uint returned);
        [PreserveSig] int KsEvent(IntPtr evt, uint evtLength, IntPtr data, uint dataLength, out uint returned);
    }

    public class PropertyRead
    {
        public uint Id;
        public uint Flags;
        public int BufferSize;
        public string HResult;
        public uint Returned;
        public string Hex;
    }

    public class NodeRead
    {
        public uint Node;
        public string Type;
        public List<PropertyRead> Properties = new List<PropertyRead>();
    }

    public class Snapshot
    {
        public string CapturedAt;
        public string Name;
        public string DevicePath;
        public string ExtensionGuid;
        public string Access = "Read-only: GET and BASICSUPPORT only";
        public List<NodeRead> Nodes = new List<NodeRead>();
    }

    // Capture() and the helpers in this file only read device properties.
    public static partial class Probe
    {
        static readonly Guid ExtensionGuid = new Guid("C987A729-59D3-4569-8467-FF0849FC19E8");
        static readonly Guid DeviceSpecific = new Guid("941C7AC0-C559-11D0-8A2B-00A0C9255AC1");
        const uint Topology = 0x10000000;
        const uint Get = 1;
        const uint BasicSupport = 0x200;

        static PropertyRead Read(IKsControl control, uint node, uint id, uint flags, int size)
        {
            if (flags != (Topology | Get) && flags != (Topology | BasicSupport))
                throw new ArgumentException("Only GET and BASICSUPPORT are allowed");
            if (size < 0 || size > 4096) throw new ArgumentOutOfRangeException("size");
            byte[] header = new byte[32];
            Array.Copy(ExtensionGuid.ToByteArray(), header, 16);
            Array.Copy(BitConverter.GetBytes(id), 0, header, 16, 4);
            Array.Copy(BitConverter.GetBytes(flags), 0, header, 20, 4);
            Array.Copy(BitConverter.GetBytes(node), 0, header, 24, 4);
            IntPtr property = Marshal.AllocHGlobal(32);
            IntPtr data = size == 0 ? IntPtr.Zero : Marshal.AllocHGlobal(size);
            try
            {
                Marshal.Copy(header, 0, property, 32);
                if (size > 0) Marshal.Copy(new byte[size], 0, data, size);
                uint returned;
                int hr = control.KsProperty(property, 32, data, (uint)size, out returned);
                byte[] bytes = new byte[(int)Math.Min(returned, (uint)size)];
                if (bytes.Length > 0) Marshal.Copy(data, bytes, 0, bytes.Length);
                return new PropertyRead { Id = id, Flags = flags, BufferSize = size,
                    HResult = "0x" + hr.ToString("X8"), Returned = returned,
                    Hex = BitConverter.ToString(bytes).Replace("-", " ") };
            }
            finally { Marshal.FreeHGlobal(property); if (data != IntPtr.Zero) Marshal.FreeHGlobal(data); }
        }

        internal static T WithDevice<T>(Func<IKsTopologyInfo, IKsControl, string, string, T> action)
        {
            return WithFilter((filter, name, path) =>
            {
                var topology = filter as IKsTopologyInfo;
                var control = filter as IKsControl;
                if (topology == null || control == null) throw new InvalidOperationException("KS interfaces unavailable");
                return action(topology, control, name, path);
            });
        }

        internal static T WithFilter<T>(Func<object, string, string, T> action)
        {
            object deviceEnum = Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("62BE5D10-60EB-11D0-BD3B-00A0C911CE86")));
            IEnumMoniker enumerator = null;
            try
            {
                Guid category = new Guid("860BB310-5D01-11D0-BD3B-00A0C911CE86");
                if (((IDeviceEnum)deviceEnum).CreateClassEnumerator(ref category, out enumerator, 0) != 0)
                    throw new InvalidOperationException("No DirectShow camera found");
                IMoniker[] moniker = new IMoniker[1];
                while (enumerator.Next(1, moniker, IntPtr.Zero) == 0)
                {
                    object bag = null, filter = null;
                    try
                    {
                        Guid bagId = typeof(IPropertyBag).GUID;
                        moniker[0].BindToStorage(null, null, ref bagId, out bag);
                        object name, path;
                        ((IPropertyBag)bag).Read("FriendlyName", out name, IntPtr.Zero);
                        ((IPropertyBag)bag).Read("DevicePath", out path, IntPtr.Zero);
                        string devicePath = Convert.ToString(path);
                        if (Convert.ToString(name) != "CM400" ||
                            devicePath.IndexOf("vid_0603&pid_8612", StringComparison.OrdinalIgnoreCase) < 0) continue;
                        Guid filterId = new Guid("56A86895-0AD4-11CE-B03A-0020AF0BA770");
                        moniker[0].BindToObject(null, null, ref filterId, out filter);
                        return action(filter, Convert.ToString(name), devicePath);
                    }
                    finally
                    {
                        if (filter != null) Marshal.ReleaseComObject(filter);
                        if (bag != null) Marshal.ReleaseComObject(bag);
                        Marshal.ReleaseComObject(moniker[0]);
                    }
                }
                throw new InvalidOperationException("CM400 with the expected USB hardware ID not found");
            }
            finally
            {
                if (enumerator != null) Marshal.ReleaseComObject(enumerator);
                Marshal.ReleaseComObject(deviceEnum);
            }
        }

        public static Snapshot Capture()
        {
            return WithDevice((topology, control, name, path) =>
            {
                var snapshot = new Snapshot { CapturedAt = DateTimeOffset.UtcNow.ToString("o"),
                    Name = name, DevicePath = path, ExtensionGuid = ExtensionGuid.ToString() };
                uint count;
                Marshal.ThrowExceptionForHR(topology.GetNumNodes(out count));
                if (count > 64) throw new InvalidOperationException("Unexpected topology size");
                for (uint n = 0; n < count; n++)
                {
                    Guid type;
                    Marshal.ThrowExceptionForHR(topology.GetNodeType(n, out type));
                    var node = new NodeRead { Node = n, Type = type.ToString() };
                    snapshot.Nodes.Add(node);
                    if (type != DeviceSpecific) continue;
                    for (uint id = 0; id <= 8; id++)
                    {
                        var support = Read(control, n, id, Topology | BasicSupport, 4);
                        node.Properties.Add(support);
                        if (support.HResult != "0x00000000") continue;
                        node.Properties.Add(Read(control, n, id, Topology | BasicSupport, 2048));
                        var length = Read(control, n, id, Topology | Get, 0);
                        node.Properties.Add(length);
                        if (length.Returned > 0 && length.Returned <= 4096)
                        {
                            node.Properties.Add(Read(control, n, id, Topology | Get, (int)length.Returned));
                        }
                        else
                        {
                            foreach (int size in new int[] { 1, 2, 4, 8, 16, 32, 64, 128, 256, 512 })
                            {
                                var current = Read(control, n, id, Topology | Get, size);
                                node.Properties.Add(current);
                                if (current.HResult == "0x00000000") break;
                            }
                        }
                    }
                }
                return snapshot;
            });
        }
    }
}
