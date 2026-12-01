Server.killAll;
s.reboot;
(
// --- SETUP ---
OSCdef.freeAll;
Window.closeAll;

s.options.sampleRate = 48000;
s.options.hardwareBufferSize = 1024;
s.options.memSize = 65536;

s.waitForBoot({

    // --- PREPARAZIONE ---
    s.freeAll;
    Buffer.freeAll;
    s.sync;

    ~busDry = Bus.audio(s, 2);

    // Buffer Audio
    ~soundPath = PathName(thisProcess.nowExecutingPath).parentPath ++ "Layers/";
    ~files = ["1.mp3", "2.mp3", "3.mp3", "4.mp3", "5.mp3", "6.mp3"];

    // Safety check
    if(File.exists(~soundPath).not) { "⚠️ CARTELLA 'Layers' NON TROVATA!".warn };

    // [!!] Carichiamo due versioni per ogni file:
    // 1) Stereo per PlayBuf (tracce clean)
    // 2) Mono (solo canale 0) perché GrainBuf accetta esclusivamente buffer a 1 canale
    ~buffersStereo = ~files.collect { |f| Buffer.read(s, ~soundPath ++ f); };
    ~buffersMono   = ~files.collect { |f| Buffer.readChannel(s, ~soundPath ++ f, channels: [0]); };

    // Buffer Oscilloscopio
    ~scopeBuf = Buffer.alloc(s, 1024, 2);

    s.sync;
    "Buffer Audio Caricati (Stereo + Mono per granulatore).".postln;

    // --- SYNTHS ---
    NetAddr("127.0.0.1", 57120);
    ~lastN = 0;

    SynthDef(\texturePlayer, {
        // [!!] Sostituito 'buf' con 'bufStereo' e 'bufMono' + aggiunti parametri orbita stereo (panSpeed, panDepth, panPhase)
        |bufStereo, bufMono, amp = 0, grainMix = 0, cleanLevel = 1,
        dens = 1, grainDur = 2, panSpread = 0, jitter = 0,
        panSpeed = 0.05, panDepth = 0.0, panPhase = 0.0,
        timeStretch = 1.0, // 1 = normale, 0.5 = metà velocità
        pitchJitter = 0.0, // 0 = intonato, 0.1 = stonato
        out = 0|

        var cleanSig, grainSig, finalSig;
        var grainTrig, grainPos, grainPan, cleanPan, warpedRate;

        // Rallenta e oscilla, ma SOLO per la texture granulare
        warpedRate = timeStretch.lag(4.0) * LFNoise1.kr(0.2).range(1 - pitchJitter, 1 + pitchJitter);

        // [!!] Clean con movimento stereo continuo e sfasato per ogni traccia
        cleanSig = PlayBuf.ar(2, bufStereo, BufRateScale.kr(bufStereo), loop: 1);
        cleanPan = SinOsc.kr(panSpeed.lag(3.0), panPhase, panDepth.lag(3.0));
        cleanSig = Balance2.ar(cleanSig[0], cleanSig[1], cleanPan) * cleanLevel.lag(2.0);

        // Granulator "CLOUDY"
        grainTrig = Impulse.kr(dens.lag(5.0));

        grainPos = LFNoise1.kr(0.05 * timeStretch).range(0, 1) + (LFNoise0.kr(dens) * jitter);
        grainPos = grainPos.clip(0, 1);
        grainPan = TRand.kr(panSpread.neg, panSpread, grainTrig);

        // [!!] Ora legge da 'bufMono': i grani e il loro panning stereo funzionano realmente
        grainSig = GrainBuf.ar(2, grainTrig, grainDur.lag(2.0), bufMono, warpedRate, grainPos, 4, grainPan);

        // Filtro sui grani: se rallentano, diventano più scuri e lontani
        grainSig = LPF.ar(grainSig, timeStretch.linlin(0.7, 1, 4000, 16000));

        // Gain reduction
        grainSig = grainSig * 0.5;

        // Mix
        finalSig = cleanSig + (grainSig * grainMix.lag(3.0));
        finalSig = finalSig * Lag.kr(amp, 1.5);
        finalSig = finalSig.tanh;

        Out.ar(out, finalSig);
    }).add;

    SynthDef(\masterFX, {
        |inBus, out = 0, revMix = 0.3, roomSize = 0.5|
        var input, wet, sig;

        input = In.ar(inBus, 2);
        input = LeakDC.ar(input);

        wet = FreeVerb2.ar(
            input[0], input[1],
            mix: 1,
            room: roomSize.clip(0, 1),
            damp: 0.4
        );

        sig = XFade2.ar(input, wet, revMix.linlin(0, 1, -1, 1));
        sig = Limiter.ar(sig, 0.95, 0.01);

        ScopeOut2.ar(sig, ~scopeBuf);
        Out.ar(out, sig);
    }).add;

    s.sync;

    // --- GUI ---
    {
        var w = Window("ENTROPY ENGINE", Rect(100, 100, 700, 480)).front.alwaysOnTop_(true);
        w.background_(Color(0.1, 0.1, 0.12));

        ~bigFont = Font("Helvetica", 90, true);

        StaticText(w, Rect(20, 20, 200, 30)).string_("ENTROPY INDEX").stringColor_(Color.gray(0.8));

        ~numDisp = StaticText(w, Rect(20, 60, 150, 100))
            .string_("0")
            .font_(~bigFont)
            .stringColor_(Color.white)
            .align_(\center);

        StaticText(w, Rect(200, 20, 100, 20)).string_("CLEAN").stringColor_(Color.white);
        ~barClean = LevelIndicator(w, Rect(200, 50, 30, 200))
            .warning_(0.6).critical_(0.9)
            .style_(\continuous)
            .background_(Color.black);

        StaticText(w, Rect(260, 20, 100, 20)).string_("GRAIN").stringColor_(Color.white);
        ~barGrain = LevelIndicator(w, Rect(260, 50, 30, 200))
            .warning_(0.6).critical_(0.9)
            .style_(\continuous)
            .background_(Color.black);

        StaticText(w, Rect(320, 20, 200, 20)).string_("ACTIVE LAYERS").stringColor_(Color.white);
        ~layerLeds = 6.collect { |i|
            LevelIndicator(w, Rect(320 + (i*40), 50, 30, 150))
                .style_(\led)
                .stepWidth_(5)
                .numSteps_(15)
                .background_(Color.black);
        };

        StaticText(w, Rect(20, 270, 200, 20)).string_("VISUALIZER").stringColor_(Color.gray(0.5));
        ~scope = ScopeView(w, Rect(20, 290, 660, 150));
        ~scope.bufnum = ~scopeBuf.bufnum;
        ~scope.server = s;
        ~scope.style = 1;
        ~scope.waveColors = [Color.new255(0, 255, 255), Color.new255(255, 0, 255)];
        ~scope.background = Color.black;
        ~scope.start;

        // [!!] Chiude anche la eventuale finestra di test se presente
        w.onClose = {
            if(~testWin.notNil) { ~testWin.close };
            s.freeAll;
            OSCdef.freeAll;
        };
    }.defer;
    s.sync;

    // --- AVVIO MOTORE ---
    ~grpSource = Group.new;
    ~grpFX = Group.after(~grpSource);

    // [!!] Passiamo entrambi i buffer e distribuiamo la fase iniziale su 360° (2pi)
    // così le 6 tracce orbitano nello spazio stereo senza sovrapporsi al centro
    ~layers = ~buffersStereo.collect { |bufSt, i|
        Synth(\texturePlayer, [
            \bufStereo, bufSt,
            \bufMono, ~buffersMono[i],
            \panPhase, i * (2pi / ~buffersStereo.size),
            \out, ~busDry,
            \amp, 0,
            \grainMix, 0.1
        ], target: ~grpSource);
    };

    ~master = Synth(\masterFX, [ \inBus, ~busDry, \out, 0 ], target: ~grpFX);

    s.sync;

    // --- LOGICA AGGIORNATA ---
    ~updateLayers = { |n|
        var chaos, cleanVol, density, spread, duration, jitter;
        var revMix, revSize;
        var timeStretch, pitchJitter;
        var panSpeed, panDepth; // [!!] Variabili per il movimento stereo delle tracce clean

        var grainMap = [0.0, 0.1, 0.2, 0.4, 0.6, 0.8, 0.9];

        n = n.clip(0, ~layers.size);

        // 1. Chaos Mix
        if (n > 0) { chaos = grainMap[n]; } { chaos = 0; };

        // 2. Clean Volume
        if (n <= 3) {
            cleanVol = 1.0;
        } {
            if (n == 4) { cleanVol = 0.8; };
            if (n == 5) { cleanVol = 0.7; };
            if (n == 6) { cleanVol = 0.65; };
        };

        // Parametri atmosferici
        density = n.linlin(1, 6, 0.5, 4);
        duration = n.linlin(1, 6, 3.0, 1.5);
        jitter = n.linlin(1, 6, 0.001, 0.1);
        spread = n.linlin(1, 6, 0.3, 1.0);

        // [!!] Più sale l'entropia, più le tracce clean oscillano velocemente e ampiamente tra L e R
        panSpeed = n.linlin(1, 6, 0.04, 0.25); // Da 1 ciclo ogni 25s a 1 ciclo ogni 4s
        panDepth = n.linlin(1, 6, 0.15, 0.85); // Da quasi centrale (15%) ad apertura ampia (85%)

        revMix = n.linlin(0, 6, 0.2, 0.5);
        revSize = n.linlin(0, 6, 0.4, 0.8);

        timeStretch = n.linlin(0, 6, 1.0, 0.8);

        if(n > 2) {
            pitchJitter = n.linlin(2, 6, 0.0, 0.03);
        } {
            pitchJitter = 0;
        };

        // GUI
        {
            ~numDisp.string_(n.asInteger.asString);

            if(n >= 4) {
                ~numDisp.stringColor_(Color.new255(255, 50, 50));
            } {
                ~numDisp.stringColor_(Color.white);
            };

            ~barClean.value_(cleanVol);
            ~barGrain.value_(chaos);
            if(~testPad.notNil) { ~testPad.refresh }; // [!!] Aggiorna la grafica del pad di test se aperto
        }.defer;

        // DEBUG
        ("Lvl: " ++ n ++ " | Dur: " ++ duration.round(0.1) ++ "s | Dens: " ++ density.round(0.1) ++ "Hz").postln;
        ("      " ++ " | Speed: " ++ timeStretch.round(0.1) ++ "x | PanDepth: " ++ panDepth.round(0.01)).postln;

        // Synth
        ~layers.do { |synth, i|
            var distance, amp;
            if (i < n) {
                distance = (n - 1) - i;
                amp = 1 / (distance + 1);
            } {
                amp = 0;
            };
            { ~layerLeds[i].value_(amp); }.defer;

            synth.set(
                \amp, amp, \grainMix, chaos, \cleanLevel, cleanVol,
                \dens, density, \grainDur, duration, \panSpread, spread, \jitter, jitter,
                \panSpeed, panSpeed, \panDepth, panDepth, // [AGGIUNTO] Invio parametri panning ai synth
                \timeStretch, timeStretch,
                \pitchJitter, pitchJitter
            );
        };

        ~master.set(\revMix, revMix, \roomSize, revSize);
    };

    // --- OSC ---
    ("--- ASCOLTO SULLA PORTA: " ++ NetAddr.langPort ++ " ---").postln;

    OSCdef(\mainCtrl, { |msg|
        var n = msg[1].asInteger;
        if (n != ~lastN) {
            { ~updateLayers.(n); }.defer;
            ~lastN = n;
        };
    }, '/entropy_level', recvPort: 57120);

    "--- SISTEMA CLOUD PRONTO ---".postln;
});
)
