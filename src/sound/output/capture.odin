// SPDX-License-Identifier: GPL-2.0-or-later
package output

import sdl "vendor:sdl3"

// The microphone, open only between start_capture and stop_capture. What it
// recorded stays readable until end_capture.
Capture :: struct {
    device:sdl.AudioDeviceID,
    stream:^sdl.AudioStream,
}

// Mono 16-bit samples. The application owns SDL.InitSubSystem.
start_capture :: proc(x:^Capture,rate:int)->bool {
    end_capture(x)
    spec:=sdl.AudioSpec{format=.S16,channels=1,freq=i32(rate)}
    x.stream=sdl.CreateAudioStream(&spec,&spec)
    if x.stream!=nil do x.device=sdl.OpenAudioDevice(sdl.AUDIO_DEVICE_DEFAULT_RECORDING,&spec)
    if x.device!=0 && sdl.BindAudioStream(x.device,x.stream) do return true
    end_capture(x)
    return false
}

stop_capture :: proc(x:^Capture) {
    if x.device==0 do return
    sdl.CloseAudioDevice(x.device)
    x.device=0
    sdl.FlushAudioStream(x.stream)
}

end_capture :: proc(x:^Capture) {
    stop_capture(x)
    if x.stream!=nil do sdl.DestroyAudioStream(x.stream)
    x.stream=nil
}

captured :: proc(x:^Capture)->int {
    return x.stream==nil ? 0 : max(0,int(sdl.GetAudioStreamAvailable(x.stream)))/size_of(i16)
}

take_capture :: proc(x:^Capture,out:[]i16)->bool {
    size:=i32(len(out)*size_of(i16))
    return sdl.GetAudioStreamData(x.stream,raw_data(out),size)==size
}
