using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace Cm400Research
{
    public class FeatureTrialResult
    {
        public string CapturedAt, DevicePath, WriteHResult;
        public uint Selector=5;
        public byte Value;
        public bool Executed, CommandAccepted;
        public string Note="Unknown feature: command read-back alone does not establish its function. No automatic restore or additional writes.";
        public List<PropertyRead> Reads=new List<PropertyRead>();
    }

    public static partial class Probe
    {
        // Explicit research entry point: only CM400 selector 5 and its advertised values 1/2.
        public static FeatureTrialResult TrialFeature(byte value, bool execute)
        {
            if (value!=1 && value!=2) throw new ArgumentOutOfRangeException("value");
            using (var mutex=new Mutex(false,"Local\\Cm400ResearchCandidateExperiment"))
            {
                bool held=false;
                try
                {
                    try { held=mutex.WaitOne(0); } catch (AbandonedMutexException) { held=true; }
                    if (!held) throw new InvalidOperationException("Another CM400 command is running");
                    return WithDevice((topology, control, name, path) =>
                    {
                        var result=new FeatureTrialResult { CapturedAt=DateTimeOffset.UtcNow.ToString("o"), DevicePath=path, Value=value };
                        uint count, node=uint.MaxValue;
                        Marshal.ThrowExceptionForHR(topology.GetNumNodes(out count));
                        if (count>64) throw new InvalidOperationException("Unexpected topology size");
                        for (uint n=0; n<count; n++)
                        {
                            Guid type; Marshal.ThrowExceptionForHR(topology.GetNodeType(n,out type));
                            if (type!=DeviceSpecific) continue;
                            var info=Read(control,n,0,Topology|Get,23);
                            if (info.HResult=="0x00000000" && info.Returned==23 && info.Hex.StartsWith("29 A7 87 C9 D3 59 69 45 84 67 FF 08 49 FC 19 E8 08 ",StringComparison.Ordinal))
                            {
                                if (node!=uint.MaxValue) throw new InvalidOperationException("Ambiguous extension nodes");
                                node=n;
                            }
                        }
                        if (node==uint.MaxValue) throw new InvalidOperationException("Expected CM400 extension descriptor unavailable");
                        var support=Read(control,node,5,Topology|BasicSupport,4);
                        var range=Read(control,node,5,Topology|BasicSupport,2048);
                        var length=Read(control,node,5,Topology|Get,0);
                        var baseline=Read(control,node,5,Topology|Get,1);
                        result.Reads.Add(support); result.Reads.Add(range); result.Reads.Add(length); result.Reads.Add(baseline);
                        if (support.HResult!="0x00000000" || support.Hex!="03 00 00 00" || range.HResult!="0x00000000" || range.Returned!=59 || !range.Hex.EndsWith("01 01 02",StringComparison.Ordinal) ||
                            length.HResult!="0x800700EA" || length.Returned!=1 || baseline.HResult!="0x00000000" || baseline.Returned!=1)
                            throw new InvalidOperationException("Selector 5 support, range or length does not match the observed interface");
                        if (!execute) return result;
                        byte[] header=new byte[32];
                        Array.Copy(ExtensionGuid.ToByteArray(),header,16);
                        Array.Copy(BitConverter.GetBytes(5u),0,header,16,4);
                        Array.Copy(BitConverter.GetBytes(Topology|2u),0,header,20,4);
                        Array.Copy(BitConverter.GetBytes(node),0,header,24,4);
                        IntPtr property=Marshal.AllocHGlobal(32), data=Marshal.AllocHGlobal(1);
                        try
                        {
                            Marshal.Copy(header,0,property,32); Marshal.WriteByte(data,value);
                            uint returned; result.Executed=true;
                            int hr=control.KsProperty(property,32,data,1,out returned);
                            result.WriteHResult="0x"+hr.ToString("X8"); result.CommandAccepted=hr>=0;
                        }
                        finally { Marshal.FreeHGlobal(property); Marshal.FreeHGlobal(data); }
                        if (result.CommandAccepted)
                        {
                            Thread.Sleep(300);
                            result.Reads.Add(Read(control,node,5,Topology|Get,1));
                            result.Reads.Add(Read(control,node,4,Topology|Get,1));
                        }
                        return result;
                    });
                }
                finally { if (held) mutex.ReleaseMutex(); }
            }
        }
    }
}
