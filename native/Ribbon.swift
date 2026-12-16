import SwiftUI

struct Ribbon: View {
    @EnvironmentObject var model: Studio
    @Environment(\.colorScheme) var scheme
    var body: some View {
        MetalSurface(meter:model.meter,recording:model.activity.recording,
                     writing:model.liveWriting,reduceMotion:model.reduced,
                     paused:!model.studioVisible,hover:false,pointer:.zero,
                     ribbon:true,dark:scheme == .dark)
    }
}

// Each instance draws one continuous strand. The two strip edges carry a
// one-pixel antialiasing fringe, including at non-Retina display scales.
let ribbonSource = """
struct Waves {
    float width, height, scale, time, level, recording, writing, dark;
};
struct WaveVertex {
    float4 position [[position]];
    float4 color;
    float edge;
    float halfWidth;
};
float wave(float x, float v, constant Waves &w) {
    float t = w.time;
    float env = pow(max(0.f, 1.-abs(x)),.66) * (.62+.38*sin(8.*x-.46*t+.9));
    float a = sin(11.*x + 1.65*v+.51*t + sin(t*.72+x*4.)*.63);
    float b = cos(18.*x - t*.54 + 1.83*v);
    float c = sin(23.*x + 1.2*t - 3.4*v);
    float amp = min(.325*w.height, 81.*w.scale)*(.89+.45*w.level);
    float dy = amp*env*(a+.35*b+.26*c+(v-.5)*(1.1+w.level));
    float headroom = .465*w.height;
    return headroom*tanh(dy/headroom);
}
vertex WaveVertex waveStrip(uint vid [[vertex_id]], uint strand [[instance_id]],
                            constant Waves &w [[buffer(0)]]) {
    float u = float(vid/2)/192.;
    float x = u*2.-1.;
    float v = float(strand)/29.;
    float side = (vid&1u)==0 ? -1. : 1.;
    float halfWidth = ((strand % 7)==0 ? .525 : .29)*w.scale;
    float y = wave(x,v,w);
    float slope = (wave(x+.004,v,w)-wave(x-.004,v,w))/(w.width*.004);
    float2 normal = normalize(float2(-slope,1.));
    float edge = (halfWidth+1.)*side;
    float2 pos = float2(x, -2.*y/w.height) + edge*normal*float2(2./w.width,-2./w.height);
    float3 outer = mix(float3(.16,.77,.99),float3(.36,.33,.98),w.writing);
    float3 inner = mix(float3(.02,.48,1.),float3(.72,.22,.99),w.writing);
    float3 center = mix(float3(.30,.27,.95),float3(1.,.16,.58),w.writing);
    float3 right = mix(float3(.72,.17,1.),inner,w.writing);
    float3 last = mix(float3(.34,.29,1.),outer,w.writing);
    outer = mix(outer,float3(1.,.57,.06),w.recording);
    inner = mix(inner,float3(1.,.13,.39),w.recording);
    center = mix(center,float3(.98,.12,.19),w.recording);
    right = mix(right,float3(1.,.13,.39),w.recording);
    last = mix(last,outer,w.recording);
    float p = 6.*u;
    float3 color = mix(outer,inner,saturate(p-1.));
    color = mix(color,center,saturate(p-2.));
    color = mix(color,right,saturate(p-3.));
    color = mix(color,last,saturate(p-4.));
    float alpha = saturate(min(p,6.-p))*(.52+.10*w.dark)*(.5+.5*sin(M_PI_F*v));
    return {float4(pos,0.,1.),float4(color*alpha,alpha),edge,halfWidth};
}
fragment float4 waveInk(WaveVertex point [[stage_in]]) {
    float coverage = min(2.*point.halfWidth, saturate(point.halfWidth+.5-abs(point.edge)));
    return point.color*coverage;
}
"""
