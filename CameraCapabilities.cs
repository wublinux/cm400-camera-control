using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Cm400Research
{
    [ComImport, Guid("C6E13360-30AC-11D0-A18C-00A0C9118956"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IVideoAdjust
    {
        [PreserveSig] int GetRange(int property, out int minimum, out int maximum, out int step, out int defaultValue, out int flags);
        [PreserveSig] int Set(int property, int value, int flags);
        [PreserveSig] int Get(int property, out int value, out int flags);
    }

    [ComImport, Guid("C6E13370-30AC-11D0-A18C-00A0C9118956"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ICameraAdjust
    {
        [PreserveSig] int GetRange(int property, out int minimum, out int maximum, out int step, out int defaultValue, out int flags);
        [PreserveSig] int Set(int property, int value, int flags);
        [PreserveSig] int Get(int property, out int value, out int flags);
    }

    [ComImport, Guid("56A86895-0AD4-11CE-B03A-0020AF0BA770"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IFilterPins
    {
        [PreserveSig] int GetClassID(out Guid clsid);
        [PreserveSig] int Stop();
        [PreserveSig] int Pause();
        [PreserveSig] int Run(long start);
        [PreserveSig] int GetState(int timeout, out int state);
        [PreserveSig] int SetSyncSource(IntPtr clock);
        [PreserveSig] int GetSyncSource(out IntPtr clock);
        [PreserveSig] int EnumPins(out IPinEnum pins);
    }

    [ComImport, Guid("56A86892-0AD4-11CE-B03A-0020AF0BA770"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPinEnum
    {
        [PreserveSig] int Next(uint count, [Out, MarshalAs(UnmanagedType.LPArray, ArraySubType=UnmanagedType.IUnknown, SizeParamIndex=0)] object[] pins, IntPtr fetched);
        [PreserveSig] int Skip(uint count);
        [PreserveSig] int Reset();
        [PreserveSig] int Clone(out IPinEnum other);
    }

    [ComImport, Guid("C6E13340-30AC-11D0-A18C-00A0C9118956"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IStreamFormats
    {
        [PreserveSig] int SetFormat(IntPtr mediaType);
        [PreserveSig] int GetFormat(out IntPtr mediaType);
        [PreserveSig] int GetNumberOfCapabilities(out int count, out int size);
        [PreserveSig] int GetStreamCaps(int index, out IntPtr mediaType, IntPtr caps);
    }

    [StructLayout(LayoutKind.Sequential)]
    struct CameraMediaType
    {
        public Guid MajorType;
        public Guid SubType;
        [MarshalAs(UnmanagedType.Bool)] public bool FixedSize;
        [MarshalAs(UnmanagedType.Bool)] public bool TemporalCompression;
        public uint SampleSize;
        public Guid FormatType;
        public IntPtr Unknown;
        public uint FormatSize;
        public IntPtr Format;
    }

    public class StandardControl
    {
        public string Group, Name, RangeHResult, ReadHResult;
        public int Id;
        public bool Supported;
        public int? Minimum, Maximum, Step, Default, Current, Capabilities, CurrentFlags;
    }

    public class VideoFormat
    {
        public int Pin, Index, Width, Height;
        public string SubType, Encoding, FormatType, HResult;
        public long AverageFrameInterval;
        public long? MinFrameInterval, MaxFrameInterval;
        public double? DefaultFps, MinFps, MaxFps;
    }

    public class CapabilitySnapshot
    {
        public string CapturedAt, Name, DevicePath;
        public string Access = "Read-only: GetRange, Get, GetStreamCaps, USB GET_DESCRIPTOR; no streaming or SET";
        public List<StandardControl> Controls = new List<StandardControl>();
        public List<VideoFormat> Formats = new List<VideoFormat>();
        public List<KernelControl> KernelControls = new List<KernelControl>();
        public List<string> Errors = new List<string>();
    }

    public class KernelControl
    {
        public string Name;
        public uint Id;
        public int? Current, CurrentFlags, Capabilities;
        public List<PropertyRead> Reads = new List<PropertyRead>();
    }

    public static partial class Probe
    {
        static string Hr(int value) { return "0x" + value.ToString("X8"); }

        static void FreeMediaType(IntPtr pointer)
        {
            if (pointer == IntPtr.Zero) return;
            var media = (CameraMediaType)Marshal.PtrToStructure(pointer, typeof(CameraMediaType));
            if (media.Format != IntPtr.Zero) Marshal.FreeCoTaskMem(media.Format);
            if (media.Unknown != IntPtr.Zero) Marshal.Release(media.Unknown);
            Marshal.FreeCoTaskMem(pointer);
        }

        static VideoFormat DecodeFormat(IntPtr pointer, int pin, int index)
        {
            var media = (CameraMediaType)Marshal.PtrToStructure(pointer, typeof(CameraMediaType));
            var result = new VideoFormat { Pin=pin, Index=index, HResult=Hr(0), SubType=media.SubType.ToString(), FormatType=media.FormatType.ToString() };
            byte[] guidBytes = media.SubType.ToByteArray();
            uint code = BitConverter.ToUInt32(guidBytes, 0);
            result.Encoding = code == 0x47504A4D ? "MJPG" : code == 0x32595559 ? "YUY2" : code == 0x34363248 ? "H264" : media.SubType.ToString();
            int bitmapOffset = media.FormatType == new Guid("05589F80-C356-11CE-BF01-00AA0055595A") ? 48 :
                media.FormatType == new Guid("F72A76A0-EB0A-11D0-ACE4-0000C0CC16BA") ? 72 : -1;
            if (bitmapOffset >= 0 && media.Format != IntPtr.Zero && media.FormatSize >= bitmapOffset + 40)
            {
                result.Width = Marshal.ReadInt32(media.Format, bitmapOffset + 4);
                result.Height = Marshal.ReadInt32(media.Format, bitmapOffset + 8);
                result.AverageFrameInterval = Marshal.ReadInt64(media.Format, 40);
                if (result.AverageFrameInterval > 0) result.DefaultFps = 10000000.0 / result.AverageFrameInterval;
            }
            return result;
        }

        public static CapabilitySnapshot CaptureCapabilities()
        {
            return WithFilter((filter, name, path) =>
            {
                var result = new CapabilitySnapshot { CapturedAt=DateTimeOffset.UtcNow.ToString("o"), Name=name, DevicePath=path };
                var video = filter as IVideoAdjust;
                var camera = filter as ICameraAdjust;
                string[][] names = new string[][] {
                    new string[] {"Brightness", "Contrast", "Hue", "Saturation", "Sharpness", "Gamma", "ColorEnable", "WhiteBalance", "BacklightCompensation", "Gain", "DigitalMultiplier", "DigitalMultiplierLimit", "WhiteBalanceComponent", "PowerlineFrequency"},
                    new string[] {"Pan", "Tilt", "Roll", "Zoom", "Exposure", "Iris", "Focus", "ScanMode", "Privacy", "PanTilt", "PanRelative", "TiltRelative", "RollRelative", "ZoomRelative", "ExposureRelative", "IrisRelative", "FocusRelative", "PanTiltRelative", "FocalLength", "AutoExposurePriority"}
                };
                for (int group=0; group<2; group++)
                {
                    for (int id=0; id<names[group].Length; id++)
                    {
                        var item = new StandardControl { Group=group==0 ? "VideoProcAmp" : "CameraControl", Name=names[group][id], Id=id };
                        int min=0, max=0, step=0, def=0, flags=0, current=0, currentFlags=0;
                        int hr = unchecked((int)0x80004002);
                        if (group==0 && video!=null) hr=video.GetRange(id, out min, out max, out step, out def, out flags);
                        if (group==1 && camera!=null) hr=camera.GetRange(id, out min, out max, out step, out def, out flags);
                        item.RangeHResult=Hr(hr); item.Supported=hr>=0;
                        if (hr>=0)
                        {
                            item.Minimum=min; item.Maximum=max; item.Step=step; item.Default=def; item.Capabilities=flags;
                            hr=group==0 ? video.Get(id, out current, out currentFlags) : camera.Get(id, out current, out currentFlags);
                            item.ReadHResult=Hr(hr);
                            if (hr>=0) { item.Current=current; item.CurrentFlags=currentFlags; }
                        }
                        result.Controls.Add(item);
                    }
                }
                var kernel=filter as IKsControl;
                if (kernel!=null)
                {
                    for (uint id=0; id<names[0].Length; id++)
                    {
                        var item=new KernelControl { Id=id, Name=names[0][id] };
                        byte[] data;
                        item.Reads.Add(ReadVideoKernelControl(kernel, id, 0x200, 512, out data));
                        var read=ReadVideoKernelControl(kernel, id, 1, 40, out data);
                        item.Reads.Add(read);
                        if (read.HResult==Hr(0) && data.Length>=36)
                        {
                            item.Current=BitConverter.ToInt32(data,24);
                            item.CurrentFlags=BitConverter.ToInt32(data,28);
                            item.Capabilities=BitConverter.ToInt32(data,32);
                        }
                        result.KernelControls.Add(item);
                    }
                }
                IPinEnum pins=null;
                try
                {
                    int hr=((IFilterPins)filter).EnumPins(out pins);
                    Marshal.ThrowExceptionForHR(hr);
                    object[] pin=new object[1]; int pinIndex=0;
                    while (pins.Next(1, pin, IntPtr.Zero)==0)
                    {
                        try
                        {
                            var formats=pin[0] as IStreamFormats;
                            if (formats==null) { pinIndex++; continue; }
                            int count, size;
                            hr=formats.GetNumberOfCapabilities(out count, out size);
                            Marshal.ThrowExceptionForHR(hr);
                            if (count<0 || count>1024 || size<1 || size>4096) throw new InvalidOperationException("Unexpected stream capability size");
                            IntPtr caps=Marshal.AllocHGlobal(size);
                            try
                            {
                                for (int i=0; i<count; i++)
                                {
                                    IntPtr media=IntPtr.Zero;
                                    try
                                    {
                                        Marshal.Copy(new byte[size], 0, caps, size);
                                        hr=formats.GetStreamCaps(i, out media, caps);
                                        if (hr<0 || media==IntPtr.Zero) { result.Errors.Add("Pin " + pinIndex + " format " + i + ": " + Hr(hr)); continue; }
                                        var entry=DecodeFormat(media, pinIndex, i);
                                        // VIDEO_STREAM_CONFIG_CAPS has its two 64-bit intervals at offsets 104 and 112.
                                        if (size>=128)
                                        {
                                            entry.MinFrameInterval=Marshal.ReadInt64(caps, 104);
                                            entry.MaxFrameInterval=Marshal.ReadInt64(caps, 112);
                                            if (entry.MinFrameInterval>0) entry.MaxFps=10000000.0/entry.MinFrameInterval.Value;
                                            if (entry.MaxFrameInterval>0) entry.MinFps=10000000.0/entry.MaxFrameInterval.Value;
                                        }
                                        result.Formats.Add(entry);
                                    }
                                    finally { FreeMediaType(media); }
                                }
                            }
                            finally { Marshal.FreeHGlobal(caps); }
                        }
                        finally { Marshal.ReleaseComObject(pin[0]); }
                        pinIndex++;
                    }
                }
                catch (Exception e) { result.Errors.Add("Stream formats: " + e.Message); }
                finally { if (pins!=null) Marshal.ReleaseComObject(pins); }
                return result;
            });
        }

        static PropertyRead ReadVideoKernelControl(IKsControl control, uint id, uint flags, int size, out byte[] output)
        {
            if (flags!=1 && flags!=0x200) throw new ArgumentException("Only GET and BASICSUPPORT are allowed");
            // GET requires the complete KSPROPERTY_VIDEOPROCAMP_S request, padded to 40 bytes.
            byte[] header=new byte[flags==1 ? 40 : 24];
            Array.Copy(new Guid("C6E13360-30AC-11D0-A18C-00A0C9118956").ToByteArray(),header,16);
            Array.Copy(BitConverter.GetBytes(id),0,header,16,4);
            Array.Copy(BitConverter.GetBytes(flags),0,header,20,4);
            IntPtr property=Marshal.AllocHGlobal(header.Length), buffer=Marshal.AllocHGlobal(size);
            try
            {
                Marshal.Copy(header,0,property,header.Length); Marshal.Copy(new byte[size],0,buffer,size);
                uint returned;
                int hr=control.KsProperty(property,(uint)header.Length,buffer,(uint)size,out returned);
                output=new byte[(int)Math.Min(returned,(uint)size)];
                if (output.Length>0) Marshal.Copy(buffer,output,0,output.Length);
                return new PropertyRead { Id=id, Flags=flags, BufferSize=size, HResult=Hr(hr), Returned=returned, Hex=BitConverter.ToString(output).Replace("-"," ") };
            }
            finally { Marshal.FreeHGlobal(property); Marshal.FreeHGlobal(buffer); }
        }

        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        static extern bool DeviceIoControl(SafeFileHandle device, uint code, byte[] input, int inputLength, byte[] output, int outputLength, out int returned, IntPtr overlapped);

        public static byte[] ReadUsbConfiguration(string hubPath, uint port)
        {
            if (String.IsNullOrEmpty(hubPath) || !hubPath.StartsWith(@"\\?\USB#", StringComparison.OrdinalIgnoreCase)) throw new ArgumentException("USB hub path required");
            if (port<1 || port>255) throw new ArgumentOutOfRangeException("port");
            using (var handle=CreateFile(hubPath, 0x40000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero))
            {
                if (handle.IsInvalid) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
                byte[] request=new byte[4108], output=new byte[4108];
                Array.Copy(BitConverter.GetBytes(port), 0, request, 0, 4);
                request[4]=0x80; request[5]=6; request[7]=2;
                request[10]=0; request[11]=0x10;
                int returned;
                if (!DeviceIoControl(handle, 0x220410, request, request.Length, output, output.Length, out returned, IntPtr.Zero)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
                if (returned<21 || output[12]!=9 || output[13]!=2) throw new InvalidOperationException("Invalid USB configuration descriptor");
                int total=BitConverter.ToUInt16(output,14);
                if (total>returned-12) throw new InvalidOperationException("Incomplete USB configuration descriptor");
                byte[] descriptor=new byte[total]; Array.Copy(output,12,descriptor,0,total); return descriptor;
            }
        }
    }
}
