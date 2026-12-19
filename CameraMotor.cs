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

    public class MotorStateResult
    {
        public string CapturedAt;
        public string DevicePath;
        public uint Selector = 4;
        public string CurrentHex;
        public string LiftState;
        public string HResult;
        public string Note = "Read-back reflects the last lift command (01=Up, 02=Down), not tilt angle or measured physical position.";
    }

    public static partial class Probe
    {
        public const byte TiltMin = 10; // 0x0A: most upward tilt
        public const byte TiltMax = 20; // 0x14: most downward tilt (default after Up/0x01)

        static int WriteMotorCommand(IKsControl control, uint node, byte value)
        {
            if (value != 1 && value != 2 && (value < TiltMin || value > TiltMax))
                throw new ArgumentOutOfRangeException("value");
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

        static uint FindValidatedMotorNode(IKsTopologyInfo topology, IKsControl control, List<PropertyRead> reads)
        {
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
            if (reads != null) { reads.Add(support); reads.Add(length); }
            if (support.HResult != "0x00000000" || support.Hex != "03 00 00 00" ||
                length.HResult != "0x800700EA" || length.Returned != 1)
                throw new InvalidOperationException("Motor control support or length does not match the validated interface");
            return node;
        }

        public static MotorStateResult ReadMotorState()
        {
            return WithDevice((topology, control, name, path) =>
            {
                uint node = FindValidatedMotorNode(topology, control, null);
                var current = Read(control, node, 4, Topology | Get, 1);
                string liftState = "Unknown";
                if (current.HResult == "0x00000000" && current.Returned == 1)
                {
                    if (current.Hex == "01") liftState = "Up";
                    else if (current.Hex == "02") liftState = "Down";
                }
                return new MotorStateResult
                {
                    CapturedAt = DateTimeOffset.UtcNow.ToString("o"),
                    DevicePath = path,
                    CurrentHex = current.Hex,
                    LiftState = liftState,
                    HResult = current.HResult
                };
            });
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
                        uint node = FindValidatedMotorNode(topology, control, result.Reads);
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

        public static MotorCommandResult SetMotorTilt(byte level)
        {
            if (level < TiltMin || level > TiltMax)
                throw new ArgumentOutOfRangeException("level", "Tilt level must be between 10 (0x0A) and 20 (0x14).");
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
                        var result = new MotorCommandResult
                        {
                            SentAt = DateTimeOffset.UtcNow.ToString("o"),
                            DevicePath = path,
                            Direction = "Tilt",
                            Value = level,
                            Note = "Tilt command 0x0A-0x14 is write-only in effect; selector 4 read-back remains 01 and does not report tilt angle."
                        };
                        uint node = FindValidatedMotorNode(topology, control, result.Reads);
                        var before = Read(control, node, 4, Topology | Get, 1);
                        result.Reads.Add(before);
                        if (before.HResult != "0x00000000" || before.Returned != 1 || before.Hex != "01")
                            throw new InvalidOperationException("Camera must be in raised state (selector 4 = 01) before adjusting tilt.");
                        int hr = WriteMotorCommand(control, node, level);
                        result.WriteHResult = "0x" + hr.ToString("X8");
                        result.CommandAccepted = hr >= 0;
                        if (hr < 0) { result.Error = "Tilt command was rejected: " + result.WriteHResult; return result; }
                        Thread.Sleep(100);
                        var after = Read(control, node, 4, Topology | Get, 1);
                        result.Reads.Add(after);
                        result.ReadBackMatches = after.HResult == "0x00000000" && after.Returned == 1 && after.Hex == "01";
                        return result;
                    });
                }
                finally { if (held) mutex.ReleaseMutex(); }
            }
        }
    }
}
