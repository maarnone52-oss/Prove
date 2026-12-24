// ArnoImpact per Mac, da High Sierra (10.13) in poi. Mostra la pagina inclusa nell'app (Web/index.html):
// sceglie le foto dal Finder (convertendo le HEIC in JPG) e salva i file con la finestra «Salva».
// Avviata con --prova CARTELLA esegue un controllo automatico e si chiude.
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

@interface App : NSObject <NSApplicationDelegate, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler>
@property NSWindow *win;
@property WKWebView *web;
@end

@implementation App
- (void)menu {
    NSMenu *bar = [NSMenu new];
    NSMenuItem *a = [bar addItemWithTitle:@"" action:nil keyEquivalent:@""], *m = [bar addItemWithTitle:@"Modifica" action:nil keyEquivalent:@""];
    a.submenu = [NSMenu new];
    [a.submenu addItemWithTitle:@"Informazioni su ArnoImpact" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [a.submenu addItem:[NSMenuItem separatorItem]];
    [a.submenu addItemWithTitle:@"Esci da ArnoImpact" action:@selector(terminate:) keyEquivalent:@"q"];
    m.submenu = [[NSMenu alloc] initWithTitle:@"Modifica"];
    [m.submenu addItemWithTitle:@"Taglia" action:@selector(cut:) keyEquivalent:@"x"];
    [m.submenu addItemWithTitle:@"Copia" action:@selector(copy:) keyEquivalent:@"c"];
    [m.submenu addItemWithTitle:@"Incolla" action:@selector(paste:) keyEquivalent:@"v"];
    [m.submenu addItemWithTitle:@"Seleziona tutto" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSApp.mainMenu = bar;
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    [self menu];
    WKWebViewConfiguration *c = [WKWebViewConfiguration new];
    [c.userContentController addScriptMessageHandler:self name:@"save"];
    NSRect s = NSScreen.mainScreen ? NSScreen.mainScreen.visibleFrame : NSMakeRect(0, 0, 1280, 760);
    NSRect r = NSMakeRect(0, 0, MIN(1440, s.size.width), MIN(900, s.size.height - 22));
    self.win = [[NSWindow alloc] initWithContentRect:r styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    self.win.releasedWhenClosed = NO;
    self.win.title = @"ArnoImpact PROVA";
    self.win.minSize = NSMakeSize(900, 560);
    self.web = [[WKWebView alloc] initWithFrame:r configuration:c];
    self.web.UIDelegate = self;
    self.web.navigationDelegate = self;
    self.win.contentView = self.web;
    [self.win center];
    [self.win makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    NSURL *u = [NSBundle.mainBundle URLForResource:@"index" withExtension:@"html" subdirectory:@"Web"];
    [self.web loadFileURL:u allowingReadAccessToURL:u.URLByDeletingLastPathComponent];
    NSArray *arg = NSProcessInfo.processInfo.arguments;
    NSUInteger i = [arg indexOfObject:@"--prova"];
    if (i != NSNotFound && i + 1 < arg.count) [self controlla:arg[i + 1]];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a { return YES; }
// prima di chiudere salva il lavoro nell'archivio
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)a {
    __block BOOL fatto = NO;
    void (^fine)(void) = ^{ if (!fatto) { fatto = YES; [NSApp replyToApplicationShouldTerminate:YES]; } };
    [self.web evaluateJavaScript:@"archivia();0" completionHandler:^(id r, NSError *e) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), fine); }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), fine);
    return NSTerminateLater;
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)w { [w reload]; }
// scelta di foto o di un file di lavoro
- (void)webView:(WKWebView *)w runOpenPanelWithParameters:(WKOpenPanelParameters *)p initiatedByFrame:(WKFrameInfo *)f completionHandler:(void (^)(NSArray<NSURL *> *))fine {
    NSOpenPanel *o = [NSOpenPanel openPanel];
    o.allowsMultipleSelection = p.allowsMultipleSelection;
    [o beginSheetModalForWindow:self.win completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) { fine(nil); return; }
        NSMutableArray *L = [NSMutableArray new];
        for (NSURL *u in o.URLs) [L addObject:[self leggibile:u]];
        fine(L);
    }];
}
- (NSURL *)leggibile:(NSURL *)u {
    if (![@[@"heic", @"heif", @"tif", @"tiff"] containsObject:u.pathExtension.lowercaseString]) return u;
    NSImage *im = [[NSImage alloc] initWithContentsOfURL:u];
    NSData *t = im.TIFFRepresentation;
    NSData *j = t ? [[NSBitmapImageRep imageRepWithData:t] representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.95}] : nil;
    NSString *n = [NSString stringWithFormat:@"%@-%@.jpg", u.lastPathComponent.stringByDeletingPathExtension, [NSUUID UUID].UUIDString];
    NSURL *d = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:n]];
    return j && [j writeToURL:d atomically:YES] ? d : u;
}
// file esportati: {name, data: "data:...;base64,..."}
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m {
    if (![m.body isKindOfClass:NSDictionary.class]) return;
    NSString *n = m.body[@"name"], *s = m.body[@"data"];
    if (![n isKindOfClass:NSString.class] || ![s isKindOfClass:NSString.class]) return;
    NSRange v = [s rangeOfString:@","];
    if (v.location == NSNotFound) return;
    NSData *d = [[NSData alloc] initWithBase64EncodedString:[s substringFromIndex:v.location + 1] options:0];
    if (!d) return;
    NSSavePanel *p = [NSSavePanel savePanel];
    p.nameFieldStringValue = n;
    [p beginSheetModalForWindow:self.win completionHandler:^(NSModalResponse r) {
        NSError *e = nil;
        if (r == NSModalResponseOK && ![d writeToURL:p.URL options:NSDataWritingAtomic error:&e]) [[NSAlert alertWithError:e] beginSheetModalForWindow:self.win completionHandler:nil];
    }];
}
// controllo automatico: disegna, esporta, scrive nell'archivio e fotografa la finestra
- (void)controlla:(NSString *)dir {
    NSString *js = @"window.ESITO='';(async()=>{try{const c=rendi(1,{pieno:false}),b=await blob(c,'image/png'),p=await pdf(c),d=c.getContext('2d').getImageData(0,0,c.width,c.height).data;let n=0;for(let i=3;i<d.length;i+=4)if(d[i]>10)n++;await tx('readwrite',s=>s.put({id:'prova',ts:1,nome:'x',doc:doc,as:{},th:''}));const o=await tx('readonly',s=>s.get('prova'));await tx('readwrite',s=>s.delete('prova'));let k=0;for(const g of Object.keys(LOGO.L)){const a=await caricaAsset('t',LOGO.url(LOGO.L[g][0][1]),true);const x=foto(Object.assign({id:'t',a:'t',c:{x:0,y:0,w:1,h:1}},REG,{S:20}),200,true);if(x.getContext('2d').getImageData(x.width/2,x.height*.2|0,1,1).data)k++;}scegli([doc.els[2].id]);ESITO='OK '+VERSION+' oggetti='+doc.els.length+' pieni='+n+' png='+b.size+' pdf='+p.size+' archivio='+(o&&o.nome)+' simboli='+k;}catch(e){ESITO='ERRORE '+e+' '+(e&&e.stack);}})();0";
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self.web evaluateJavaScript:js completionHandler:^(id r, NSError *e) { if (e) NSLog(@"%@", e); }]; });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 16 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [self.web evaluateJavaScript:@"String(window.ESITO)" completionHandler:^(id r, NSError *e) {
            [[NSString stringWithFormat:@"%@", r ?: e] writeToFile:[dir stringByAppendingPathComponent:@"esito.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [self.web takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *im, NSError *e2) {
                NSData *t = im.TIFFRepresentation;
                if (t) [[[NSBitmapImageRep imageRepWithData:t] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:@"finestra.png"] atomically:YES];
                exit(0);
            }];
        }];
    });
}
@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        NSApplication *a = [NSApplication sharedApplication];
        static App *d; d = [App new];
        a.delegate = d;
        [a setActivationPolicy:NSApplicationActivationPolicyRegular];
        [a run];
    }
    return 0;
}
