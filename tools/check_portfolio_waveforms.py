#!/usr/bin/env python3
"""Check PWM duty/latched LOW and NPU latency from actual XSim VCD events."""
from pathlib import Path
import json,hashlib,sys,gzip
from datetime import datetime,timezone
root=Path(__file__).resolve().parents[1];sys.path.insert(0,str(root/'tools'))
from capture_vhdl_waveforms import TESTS,VHDL_ORDER
work=root/'build/portfolio_capture_2026-12-03/simulation';evidence=root/'docs/evidence/gui_2026-12-03'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def events(test):
    depth=0;ids={};all_events={};stamp=0
    raw_path = work/(test+'.vcd')
    archive_path = evidence/(test+'.vcd.gz')
    stream = raw_path.open() if raw_path.exists() and '--archived' not in sys.argv else gzip.open(archive_path, 'rt')
    for line in stream:
        parts=line.split()
        if not parts:continue
        if parts[0]=='$scope':depth+=1
        elif parts[0]=='$upscope':depth-=1
        elif parts[0]=='$var' and depth==1:
            ids[parts[3]]=parts[4];all_events[parts[4]]=[]
        elif line.startswith('#'):stamp=int(line[1:])
        elif line[0] in '01xz' and line[1:].strip() in ids:
            value=int(line[0]) if line[0] in '01' else None
            all_events[ids[line[1:].strip()]].append((stamp/1000,value))
        elif line[0]=='b' and len(parts)==2 and parts[1] in ids:
            bits=parts[0][1:];value=None if set(bits)&set('xz') else int(bits,2)
            all_events[ids[parts[1]]].append((stamp/1000,value))
    # VCD can repeat a resolved value at later delta cycles. Keep timestamp-final
    # values, then detect state changes; repeated assignments are not new edges.
    for name, values in all_events.items():
        timestamp_values = []
        for stamp, value in values:
            if timestamp_values and timestamp_values[-1][0] == stamp:
                timestamp_values[-1] = (stamp, value)
            else:
                timestamp_values.append((stamp, value))
        changes = []
        for item in timestamp_values:
            if not changes or changes[-1][1] != item[1]:changes.append(item)
        all_events[name] = changes
    return all_events
pwm=events('tb_pwm_scope_vhdl')
def at(name,time):return [v for t,v in pwm[name] if t<=time][-1]
def measure_period(low,high):
    rising=[t for t,v in pwm['pwm'] if v==1 and low<t<high]
    first=rising[0];second=rising[1]
    falling=next(t for t,v in pwm['pwm'] if v==0 and t>first)
    period=second-first;on=falling-first
    return {'rise_ns':first,'next_rise_ns':second,'fall_ns':falling,'period_ns':period,'high_ns':on,'duty_percent':100*on/period}
baseline=measure_period(60000,200000);derated=measure_period(350000,500000)
assert baseline['period_ns']==50000 and baseline['high_ns']==25000
assert derated['period_ns']==50000 and derated['high_ns']==12500
assert at('fault',530000)==1 and at('armed',530000)==0 and at('pwm',530000)==0
assert not any(v==1 for t,v in pwm['pwm'] if 503035<t<655000)
npu=events('tb_fft_npu_native_vhdl')
busy=next(t for t,v in npu['npu_busy'] if v==1)
done=next(t for t,v in npu['npu_done'] if v==1)
assert (done-busy)/10==18
observations={'pwm_50pct':baseline,'pwm_25pct':derated,'latched_low':{'fault_assert_ns':503035,'checked_low_until_ns':655000,'pwm_at_530us':0,'armed_at_530us':0,'requested_duty_at_530us':at('requested_duty',530000)},'npu':{'busy_assert_ns':busy,'done_assert_ns':done,'clock_ns':10,'cycles':18},'state_events_ns':{k:pwm[k] for k in ['warning','derated','fault','armed','consecutive','requested_duty']}}
(root/'reports').mkdir(exist_ok=True)
(root/'reports/portfolio_waveform_observations.json').write_text(json.dumps(observations,indent=2)+'\n')
print('PASS: PWM 20 kHz, 50%/25%, latched LOW and NPU 18 cycles')
