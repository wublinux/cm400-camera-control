using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

namespace Cm400Research
{
    public class SettingWriteResult
    {
        public string SentAt, DevicePath, Name, WriteHResult, ReadHResult;
        public int Value;
        public int? Before, After;
        public bool CommandAccepted, ReadBackMatches;
    }

    public class SettingTrialResult
    {
        public string StartedAt, Name, Error, RestoreNote;
        public int Original, RestoreValue;
        public bool Executed, RestoreVerified;
        public List<SettingWriteResult> Changes=new List<SettingWriteResult>();
        public SettingWriteResult Restore;
    }

    public class PictureSettings
    {
        public string CapturedAt, DevicePath;
        public List<StandardControl> Controls=new List<StandardControl>();
    }

    public static partial class Probe
    {
        static readonly string[] PictureNames={"Zoom","Brightness","Contrast","Hue","Saturation","Sharpness","BacklightCompensation","PowerlineFrequency"};

        static int SettingId(string name)
        {
            switch (name)
            {
                case "Zoom": return 3;
                case "Brightness": return 0;
                case "Contrast": return 1;
                case "Hue": return 2;
                case "Saturation": return 3;
                case "Sharpness": return 4;
                case "BacklightCompensation": return 8;
                case "PowerlineFrequency": return 13;
                default: throw new ArgumentException("Unrecognised camera setting", "name");
            }
        }

        static StandardControl ReadSetting(object filter,string name)
        {
            bool isZoom=name=="Zoom";
            int id=SettingId(name),min=0,max=0,step=0,def=0,cap=0,cur=0,flags=0;
            var camera=filter as ICameraAdjust;
            var video=filter as IVideoAdjust;
            int hr=isZoom ? (camera==null ? unchecked((int)0x80004002) : camera.GetRange(id,out min,out max,out step,out def,out cap)) :
                (video==null ? unchecked((int)0x80004002) : video.GetRange(id,out min,out max,out step,out def,out cap));
            var result=new StandardControl { Name=name,Id=id,Group=isZoom ? "CameraControl" : "VideoProcAmp",RangeHResult=Hr(hr),Supported=hr>=0 };
            if (hr>=0)
            {
                result.Minimum=min; result.Maximum=max; result.Step=step; result.Default=def; result.Capabilities=cap;
                hr=isZoom ? camera.Get(id,out cur,out flags) : video.Get(id,out cur,out flags);
                result.ReadHResult=Hr(hr);
                if (hr>=0) { result.Current=cur; result.CurrentFlags=flags; }
            }
            return result;
        }

        public static PictureSettings ReadPictureSettings()
        {
            return WithFilter((filter,name,path)=>
            {
                var result=new PictureSettings { CapturedAt=DateTimeOffset.UtcNow.ToString("o"),DevicePath=path };
                foreach (string key in PictureNames) result.Controls.Add(ReadSetting(filter,key));
                return result;
            });
        }

        static SettingWriteResult WriteSetting(object filter,string path,string name,int value)
        {
            var current=ReadSetting(filter,name);
            if (!current.Supported || !current.Minimum.HasValue || !current.Maximum.HasValue || !current.Current.HasValue || !current.Step.HasValue || current.Step.Value<1)
                throw new InvalidOperationException("Setting is unavailable or cannot be read: "+name);
            int min=current.Minimum.Value,max=current.Maximum.Value,step=current.Step.Value;
            if (value<min || value>max || (value-min)%step!=0) throw new ArgumentOutOfRangeException("value");
            int mode=name=="PowerlineFrequency" ? 0 : 2;
            if (mode==2 && (current.Capabilities.Value&2)==0) throw new InvalidOperationException("Manual mode is unavailable: "+name);
            var result=new SettingWriteResult { SentAt=DateTimeOffset.UtcNow.ToString("o"),DevicePath=path,Name=name,Before=current.Current,Value=value };
            int hr=name=="Zoom" ? ((ICameraAdjust)filter).Set(current.Id,value,mode) : ((IVideoAdjust)filter).Set(current.Id,value,mode);
            result.WriteHResult=Hr(hr); result.CommandAccepted=hr>=0;
            if (hr>=0)
            {
                for (int attempt=0;attempt<5;attempt++)
                {
                    if (attempt>0) Thread.Sleep(100);
                    var after=ReadSetting(filter,name);
                    result.ReadHResult=after.ReadHResult; result.After=after.Current;
                    result.ReadBackMatches=after.Current.HasValue && after.Current.Value==value;
                    if (result.ReadBackMatches) break;
                }
            }
            return result;
        }

        public static SettingWriteResult SetPictureSetting(string name,int value)
        {
            SettingId(name);
            if (name=="PowerlineFrequency" && value!=1 && value!=2) throw new ArgumentOutOfRangeException("value","Only the verified 50/60 Hz settings are exposed by the app");
            using (var mutex=new Mutex(false,"Local\\Cm400ResearchCandidateExperiment"))
            {
                bool held=false;
                try
                {
                    try { held=mutex.WaitOne(0); } catch (AbandonedMutexException) { held=true; }
                    if (!held) throw new InvalidOperationException("Another CM400 command is running");
                    return WithFilter((filter,device,path)=>WriteSetting(filter,path,name,value));
                }
                finally { if (held) mutex.ReleaseMutex(); }
            }
        }

        public static SettingTrialResult TrialPictureSetting(string name,int[] values,int durationMs,bool execute)
        {
            SettingId(name);
            if (values==null || values.Length<1 || values.Length>4 || durationMs<2000 || durationMs>10000) throw new ArgumentException("Invalid trial sequence");
            using (var mutex=new Mutex(false,"Local\\Cm400ResearchCandidateExperiment"))
            {
                bool held=false;
                try
                {
                    try { held=mutex.WaitOne(0); } catch (AbandonedMutexException) { held=true; }
                    if (!held) throw new InvalidOperationException("Another CM400 command is running");
                    return WithFilter((filter,device,path)=>
                    {
                        var baseline=ReadSetting(filter,name);
                        if (!baseline.Supported || !baseline.Current.HasValue || !baseline.Default.HasValue || !baseline.Minimum.HasValue || !baseline.Maximum.HasValue || !baseline.Step.HasValue || baseline.Step.Value<1)
                            throw new InvalidOperationException("Cannot establish a restore setting");
                        foreach (int value in values)
                            if (value<baseline.Minimum.Value || value>baseline.Maximum.Value || (value-baseline.Minimum.Value)%baseline.Step.Value!=0)
                                throw new ArgumentOutOfRangeException("values");
                        int restore=baseline.Current.Value;
                        string note="Restore original setting";
                        if (restore<baseline.Minimum.Value || restore>baseline.Maximum.Value || (restore-baseline.Minimum.Value)%baseline.Step.Value!=0)
                        { restore=baseline.Default.Value; note="Original read was outside the advertised range; restore the valid default instead"; }
                        if (restore<baseline.Minimum.Value || restore>baseline.Maximum.Value || (restore-baseline.Minimum.Value)%baseline.Step.Value!=0)
                            throw new InvalidOperationException("No valid restore value");
                        var result=new SettingTrialResult { StartedAt=DateTimeOffset.UtcNow.ToString("o"),Name=name,Original=baseline.Current.Value,RestoreValue=restore,RestoreNote=note };
                        if (!execute) return result;
                        try
                        {
                            result.Executed=true;
                            foreach (int value in values)
                            {
                                var change=WriteSetting(filter,path,name,value); result.Changes.Add(change);
                                if (!change.CommandAccepted || !change.ReadBackMatches) throw new InvalidOperationException("Write or read-back failed: "+name);
                                Thread.Sleep(durationMs);
                            }
                        }
                        catch (Exception e) { result.Error=e.Message; }
                        finally
                        {
                            result.Restore=WriteSetting(filter,path,name,restore);
                            result.RestoreVerified=result.Restore.CommandAccepted && result.Restore.ReadBackMatches;
                        }
                        return result;
                    });
                }
                finally { if (held) mutex.ReleaseMutex(); }
            }
        }
    }
}
