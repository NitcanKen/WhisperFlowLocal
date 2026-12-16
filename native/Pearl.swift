import Metal
import QuartzCore
import SwiftUI

// The shader projects each pixel onto a deforming glass shell. Refracted rays
// cross two moving pigment layers. The specular strip lights stay in world space.
private let pearlSource = """
#include <metal_stdlib>
using namespace metal;
struct Params { float time, level, writing, recording, x, y, energy, size; };
float2 rotation(float2 p, float a) {
    float s=sin(a), c=cos(a);
    return float2(c*p.x-s*p.y, s*p.x+c*p.y);
}
float band(float x, float w) { return exp(-x*x/w); }
float3 flow(float3 p, float t, float3 primary, float3 violet, float3 ice, float3 rose) {
    float f = p.y + .29*sin(p.x*3.1+t+.8*p.z) + .18*cos(p.z*3.2+.7*t-p.y) + .07*sin(6.*p.x+3.*p.y-t);
    float g = p.x + .24*cos(3.*p.y-1.5*t+2.*p.z) + .11*sin(6.*p.z+t);
    float3 pigment = mix(primary, violet, smoothstep(-.55,.58,g-.3*f));
    pigment = mix(pigment, ice, .93*band(f+.35+.27*g, .11));
    pigment = mix(pigment, rose, .84*band(g+.68*f-.66,.068));
    pigment = mix(pigment, float3(.95,.99,1.), .8*band(f+.48*g-.48,.03));
    pigment += (.37*band(f-.33*g+.57,.005) + .13*band(f-.33*g+.65,.0008))*ice;
    pigment *= 1.-.44*band(f+.15*g-.09,.055);
    return pigment;
}
kernel void pearl(texture2d<float, access::write> out [[texture(0)]], constant Params &u [[buffer(1)]],
                  uint2 pixel [[thread_position_in_grid]]) {
    uint n = uint(u.size);
    if (pixel.x>=n || pixel.y>=n) return;
    float2 p=(float2(pixel)+.5)/u.size*2.-1.;
    float t=u.time*.61, r=length(p), a=atan2(p.y,p.x);
    float distortion = (.013 + .036*u.level + .012*u.energy) * (.65*sin(3.*a+2.3*t)+.35*sin(5.*a-1.6*t));
    p /= (.944 + distortion);
    r=length(p);
    if (r>1.002) { out.write(float4(0.),pixel); return; }
    float alpha=1.-smoothstep(1.-2./u.size,1.,r);
    float z=sqrt(max(.0001, 1.-r*r));
    float3 N=normalize(float3(p,z));
    float3 ray=refract(float3(0,0,-1),N,.7);
    float3 pos=N+ray*(1.25+.47*z);
    float2 pointer=float2(u.x,u.y);
    pos.xy=rotation(pos.xy,.24*sin(t)-.63+.3*pos.z) + .09*pointer;
    pos.xy+=.09*float2(sin(5.*pos.y+1.2*t),cos(4.*pos.x-t));
    float3 blue=mix(float3(.015,.26,.99),float3(.38,.055,1.),u.writing);
    float3 purple=mix(float3(.32,.10,.96),float3(.83,.16,.99),u.writing);
    float3 sky=mix(float3(.01,.94,1.),float3(.2,.77,1.),u.writing);
    float3 pink=float3(1.,.54,.95);
    blue=mix(blue,float3(.99,.055,.25),u.recording);
    purple=mix(purple,float3(.82,.025,.53),u.recording);
    sky=mix(sky,float3(1.,.76,.3),u.recording);
    pink=mix(pink,float3(1.,.83,.65),u.recording);
    float3 color=flow(pos*1.5,t,blue,purple,sky,pink);
    float3 back=float3(rotation(p,-.68*sin(.43*t)+.7),-z);
    float3 second=flow(back, -t*.71,blue,purple,sky,pink);
    color=mix(color,second,.28+.22*sin(2.4*pos.z+1.3*t));
    float phi=4.*a+t;
    float lens=r+.06*sin(phi)*r*r+.045*cos(p.y*5.-1.4*t);
    color+=.35*band(lens-.81,.004)*mix(sky,pink,sin(a)*.5+.5);
    color+=.6*band(lens-.862,.00034)*(.5-.5*sin(2.*a+t));
    color+=.32*band(lens-.885,.00008)*(.5+.5*cos(2.*a-t));
    float3 core=mix(blue,purple,.36);
    color=mix(color,core,.68*band(r,.32));
    color=mix(color,blue,.65*band(r-.935,.0009));
    color+=.27*pow(1.-z,1.35);
    float2 light=p-.14*pointer;
    float2 q=rotation(light,-.58);
    float stripe=length((q+float2(.025,.12))*float2(.91,1.1));
    color=mix(color,float3(1.),.88*band(stripe-.7,.0036)*smoothstep(.05,.62,-q.y)*band(q.x,.24));
    color+=.49*band(stripe-.63,.011)*smoothstep(.1,.58,-q.y)*band(q.x,.56);
    color+=.48*band(length(light-float2(-.54,-.55)),.008);
    color+=.73*band(r-.967,.00029)*(.59+.41*cos(a*2.-.7));
    color+=.88*band(r-.997,.0001);
    color+=.51*band(r-.84,.002)*smoothstep(.35,.98,p.y);
    out.write(saturate(float4(color,1.))*alpha, pixel);
}
"""

private final class PearlEngine {
    static let shared = PearlEngine()
    let device = MTLCreateSystemDefaultDevice()
    let queue: MTLCommandQueue?
    private(set) var kernel: MTLComputePipelineState?
    private(set) var waves: MTLRenderPipelineState?
    init() {
        queue = device?.makeCommandQueue()
        guard let device else { return }
        do {
            let library = try device.makeLibrary(source: pearlSource + "\n" + ribbonSource, options:nil)
            if let fn = library.makeFunction(name:"pearl") {
                kernel = try device.makeComputePipelineState(function:fn)
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name:"waveStrip")
            descriptor.fragmentFunction = library.makeFunction(name:"waveInk")
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.sourceAlphaBlendFactor = .one
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            waves = try device.makeRenderPipelineState(descriptor:descriptor)
        } catch {
            NSLog("WhisperFlow shader unavailable: %@", error.localizedDescription)
        }
    }
}

// Damped springs are integrated at fixed substeps. A slow frame cannot throw
// the next one out of range, and changing direction preserves velocity.
struct Spring {
    var value: Float = 0
    private var velocity: Float = 0
    mutating func step(_ goal: Float, dt: Float, speed: Float = 14, damping: Float = 0.77) {
        var remaining = min(dt,0.08)
        while remaining > 0 {
            let h = min(remaining,1/120)
            velocity += ((goal-value)*speed*speed - 2*damping*speed*velocity)*h
            value += velocity*h
            remaining -= h
        }
    }
}

final class PearlSurface: NSView {
    var meter: Meter?
    var recording = false
    var writing = false
    var reduced = false
    var paused = false
    var pointer = CGPoint.zero
    var hover = false
    var ribbon = false
    var dark = false
    private var clock: CADisplayLink?
    private var time: Float = 1.6
    private var previous = CACurrentMediaTime()
    private var volume = Spring(), record = Spring(), style = Spring(), x = Spring(), y = Spring(), energy = Spring()
    private var still: [Float]?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func makeBackingLayer() -> CALayer {
        let surface = CAMetalLayer()
        surface.device = PearlEngine.shared.device
        surface.pixelFormat = .bgra8Unorm
        surface.isOpaque = false
        surface.framebufferOnly = false
        surface.colorspace = CGColorSpace(name:CGColorSpace.sRGB)
        return surface
    }
    override func viewDidMoveToWindow() {
        clock?.invalidate()
        clock = nil
        guard window != nil else { return }
        wantsLayer = true
        let link = displayLink(target:self,selector:#selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum:30,maximum:60,preferred:60)
        link.add(to:.main,forMode:.common)
        clock = link
    }

    // Present directly on the GPU, without copying a frame back to a CGImage.
    @objc private func tick() {
        guard !paused, let window, window.occlusionState.contains(.visible),
              let surface = layer as? CAMetalLayer, bounds.width > 1, bounds.height > 1 else { return }
        let now = CACurrentMediaTime()
        let dt = Float(now - previous)
        if !recording && !hover && dt < 0.029 { return }
        let scale = window.backingScaleFactor
        let width = Int((bounds.width * scale).rounded())
        let height = Int((bounds.height * scale).rounded())
        let size = CGSize(width:width,height:height)
        let snapshot: [Float] = [recording ? 1 : 0, writing ? 1 : 0, dark ? 1 : 0, Float(width), Float(height)]
        if reduced && still == snapshot { return }
        if surface.drawableSize != size {
            surface.contentsScale = scale
            surface.drawableSize = size
        }
        let hardware = PearlEngine.shared
        guard let command = hardware.queue?.makeCommandBuffer(), let frame = surface.nextDrawable() else { return }
        previous = now
        let input = recording ? min(1,sqrt(max(0,(meter?.input ?? 0)-0.013))*1.7) : 0
        volume.step(input,dt:dt,speed:24)
        record.step(recording ? 1 : 0,dt:dt,speed:10,damping:0.97)
        style.step(writing ? 1 : 0,dt:dt,speed:10,damping:0.97)
        energy.step(hover ? 1 : 0,dt:dt)
        x.step(Float(pointer.x),dt:dt); y.step(Float(pointer.y),dt:dt)
        if !reduced { time += min(dt,0.05)*(ribbon ? 1 : (0.74+volume.value*2.5+energy.value*0.45)) }
        still = reduced ? snapshot : nil
        let rec = reduced ? snapshot[0] : record.value
        let mode = reduced ? snapshot[1] : style.value
        if ribbon {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = frame.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
            pass.colorAttachments[0].storeAction = .store
            guard let pipeline = hardware.waves,
                  let encoder = command.makeRenderCommandEncoder(descriptor:pass) else { return }
            let level = (recording && !reduced) ? meter?.envelope ?? 0 : 0
            var args = [Float(width),Float(height),Float(scale),time,level,rec,mode,snapshot[2]]
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&args,length:32,index:0)
            encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:386,instanceCount:30)
            encoder.endEncoding()
        } else {
            guard let kernel = hardware.kernel, let encoder = command.makeComputeCommandEncoder() else { return }
            var args: [Float] = [time,reduced ? 0 : volume.value,mode,rec,x.value,y.value,energy.value,Float(width)]
            encoder.setComputePipelineState(kernel)
            encoder.setTexture(frame.texture,index:0)
            encoder.setBytes(&args,length:32,index:1)
            encoder.dispatchThreads(MTLSize(width:width,height:height,depth:1),
                                    threadsPerThreadgroup:MTLSize(width:16,height:16,depth:1))
            encoder.endEncoding()
        }
        command.present(frame)
        command.commit()
    }
}

struct MetalSurface: NSViewRepresentable {
    let meter: Meter
    let recording, writing, reduceMotion, paused, hover: Bool
    let pointer: CGPoint
    var ribbon = false
    var dark = false
    func makeNSView(context: Context) -> PearlSurface { PearlSurface() }
    func updateNSView(_ view: PearlSurface, context: Context) {
        view.ribbon = ribbon
        view.dark = dark
        view.meter = meter
        view.recording = recording
        view.writing = writing
        view.reduced = reduceMotion
        view.paused = paused
        view.hover = hover
        view.pointer = pointer
    }
}
