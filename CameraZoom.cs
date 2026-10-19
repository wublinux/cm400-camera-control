using System;
using System.Runtime.InteropServices;
using System.Threading;

namespace Cm400Research
{
    public class ZoomTrialResult
    {
        public string StartedAt, DevicePath, WriteHResult, RestoreHResult, Error;
        public int Minimum, Maximum, Step, Original, Target;
        public int? ReadAfterWrite, ReadAfterRestore;
        public bool Executed, CommandAccepted, RestoreAccepted;
    }

    public static partial class Probe
    {
        public static ZoomTrialResult TrialZoom(int target, int durationMs, bool execute)
        {
            if (durationMs<2000 || durationMs>10000) throw new ArgumentOutOfRangeException("durationMs");
            using (var mutex=new Mutex(false,"Local\\Cm400ResearchCandidateExperiment"))
            {
                bool held=false;
                try
                {
                    try { held=mutex.WaitOne(0); } catch (AbandonedMutexException) { held=true; }
                    if (!held) throw new InvalidOperationException("Another CM400 command is running");
                    return WithFilter((filter,name,path) =>
                    {
                        var camera=filter as ICameraAdjust;
                        if (camera==null) throw new InvalidOperationException("Camera controls unavailable");
                        int min,max,step,def,capabilities,original,originalFlags;
                        Marshal.ThrowExceptionForHR(camera.GetRange(3,out min,out max,out step,out def,out capabilities));
                        Marshal.ThrowExceptionForHR(camera.Get(3,out original,out originalFlags));
                        if (min!=0 || max!=40 || step!=1 || capabilities!=2 || originalFlags!=2 || original<min || original>max || target<min || target>max)
                            throw new InvalidOperationException("Zoom range or current mode differs from the probed CM400 interface");
                        var result=new ZoomTrialResult { StartedAt=DateTimeOffset.UtcNow.ToString("o"),DevicePath=path,Minimum=min,Maximum=max,Step=step,Original=original,Target=target };
                        if (!execute) return result;
                        try
                        {
                            result.Executed=true;
                            int hr=camera.Set(3,target,2);
                            result.WriteHResult="0x"+hr.ToString("X8"); result.CommandAccepted=hr>=0;
                            if (hr<0) { result.Error="Zoom command was rejected"; return result; }
                            int current,flags;
                            hr=camera.Get(3,out current,out flags);
                            if (hr>=0) result.ReadAfterWrite=current;
                            Thread.Sleep(durationMs);
                        }
                        catch (Exception e) { result.Error=e.Message; }
                        finally
                        {
                            // Restore the valid, measured standard zoom setting, including its mode.
                            int hr=camera.Set(3,original,originalFlags);
                            result.RestoreHResult="0x"+hr.ToString("X8"); result.RestoreAccepted=hr>=0;
                            int current,flags;
                            hr=camera.Get(3,out current,out flags);
                            if (hr>=0) result.ReadAfterRestore=current;
                        }
                        return result;
                    });
                }
                finally { if (held) mutex.ReleaseMutex(); }
            }
        }
    }
}
