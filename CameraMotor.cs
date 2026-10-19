using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace Cm400Research
{
    public class MotorCommandResult
    {
        public string SentAt;
        public string DevicePath;
        public string Direction;
        public uint Selector = 4;
        public byte Value;
        public bool CommandAccepted;
        public bool ReadBackMatches;
        public string WriteHResult;
        public string Error;
        public string Note = "Read-back is a command value, not a measured physical position.";
        public List<PropertyRead> Reads = new List<PropertyRead>();
    }

    public static partial class Probe
    {
        static int WriteMotorCommand(IKsControl control, uint node, byte value)
        {
            if (value != 1 && value != 2) throw new ArgumentOutOfRangeException("value");
            byte[] header = new byte[32];
            Array.Copy(ExtensionGuid.ToByteArray(), header, 16);
            Array.Copy(BitConverter.GetBytes(4u), 0, header, 16, 4);
            Array.Copy(BitConverter.GetBytes(Topology | 2u), 0, header, 20, 4);
            Array.Copy(BitConverter.GetBytes(node), 0, header, 24, 4);
            IntPtr property = Marshal.AllocHGlobal(32), data = Marshal.AllocHGlobal(1);
            try
            {
                Marshal.Copy(header, 0, property, 32);
                Marshal.WriteByte(data, value);
                uint returned;
                return control.KsProperty(property, 32, data, 1, out returned);
            }
            finally { Marshal.FreeHGlobal(property); Marshal.FreeHGlobal(data); }
        }

        public static MotorCommandResult MoveMotor(string direction)
        {
            byte value;
            if (string.Equals(direction, "Up", StringComparison.OrdinalIgnoreCase)) value = 1;
            else if (string.Equals(direction, "Down", StringComparison.OrdinalIgnoreCase)) value = 2;
            else throw new ArgumentException("Direction must be Up or Down", "direction");
            using (var mutex = new Mutex(false, "Local\\Cm400ResearchCandidateExperiment"))
            {
                bool held = false;
                try
                {
                    try { held = mutex.WaitOne(0); }
                    catch (AbandonedMutexException) { held = true; }
                    if (!held) throw new InvalidOperationException("Another CM400 command is running");
                    return WithDevice((topology, control, name, path) =>
                    {
                        var result = new MotorCommandResult { SentAt = DateTimeOffset.UtcNow.ToString("o"),
                            DevicePath = path, Direction = direction, Value = value };
                        uint count;
                        Marshal.ThrowExceptionForHR(topology.GetNumNodes(out count));
                        if (count > 64) throw new InvalidOperationException("Unexpected topology size");
                        uint node = uint.MaxValue;
                        for (uint n = 0; n < count; n++)
                        {
                            Guid type;
                            Marshal.ThrowExceptionForHR(topology.GetNodeType(n, out type));
                            if (type != DeviceSpecific) continue;
                            var info = Read(control, n, 0, Topology | Get, 23);
                            if (info.HResult == "0x00000000" && info.Returned == 23 &&
                                info.Hex.StartsWith("29 A7 87 C9 D3 59 69 45 84 67 FF 08 49 FC 19 E8 08 ", StringComparison.Ordinal))
                            {
                                if (node != uint.MaxValue) throw new InvalidOperationException("Ambiguous extension nodes");
                                node = n;
                            }
                        }
                        if (node == uint.MaxValue) throw new InvalidOperationException("Expected CM400 extension descriptor unavailable");
                        var support = Read(control, node, 4, Topology | BasicSupport, 4);
                        var length = Read(control, node, 4, Topology | Get, 0);
                        result.Reads.Add(support); result.Reads.Add(length);
                        if (support.HResult != "0x00000000" || support.Hex != "03 00 00 00" ||
                            length.HResult != "0x800700EA" || length.Returned != 1)
                            throw new InvalidOperationException("Motor control support or length does not match the validated interface");
                        // One command only. Value 0 was not established as STOP and is never sent here.
                        int hr = WriteMotorCommand(control, node, value);
                        result.WriteHResult = "0x" + hr.ToString("X8");
                        result.CommandAccepted = hr >= 0;
                        if (hr < 0) { result.Error = "Motor command was rejected: " + result.WriteHResult; return result; }
                        for (int attempt = 0; attempt < 4; attempt++)
                        {
                            Thread.Sleep(250);
                            var current = Read(control, node, 4, Topology | Get, 1);
                            result.Reads.Add(current);
                            if (current.HResult == "0x00000000" && current.Returned == 1)
                            {
                                result.ReadBackMatches = current.Hex == value.ToString("X2");
                                if (result.ReadBackMatches) break;
                            }
                        }
                        return result;
                    });
                }
                finally { if (held) mutex.ReleaseMutex(); }
            }
        }
    }
}
