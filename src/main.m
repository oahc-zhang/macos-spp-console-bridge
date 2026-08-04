#import <Cocoa/Cocoa.h>
#import <IOBluetooth/IOBluetooth.h>
#import <arpa/inet.h>
#import <errno.h>
#import <fcntl.h>
#import <netinet/in.h>
#import <sys/socket.h>
#import <unistd.h>

static const NSTimeInterval kReconnectDelay = 2.0;
static const NSTimeInterval kConnectTimeout = 15.0;
static const unsigned long long kMaxLogSize = 1024ULL * 1024ULL;
static const NSInteger kLogArchiveCount = 3;

static NSString *const kDefaultDeviceAddress = @"DeviceAddress";
static NSString *const kDefaultRFCOMMChannel = @"RFCOMMChannel";
static NSString *const kDefaultBaudRate = @"BaudRate";
static NSString *const kDefaultTCPPort = @"TCPPort";
static NSString *const kDefaultAutoStart = @"AutoStart";

static NSString *NormalizeAddress(NSString *address) {
    return [[address stringByReplacingOccurrencesOfString:@"-" withString:@":"] uppercaseString];
}

static NSString *CleanDisplayName(NSString *name) {
    return [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *IOReturnDescription(IOReturn status) {
    return [NSString stringWithFormat:@"0x%08x (%d)", status, status];
}

@interface BridgeController : NSObject <NSApplicationDelegate, IOBluetoothRFCOMMChannelDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSPopUpButton *devicePopup;
@property(nonatomic, strong) NSButton *refreshButton;
@property(nonatomic, strong) NSTextField *channelField;
@property(nonatomic, strong) NSPopUpButton *baudPopup;
@property(nonatomic, strong) NSTextField *portField;
@property(nonatomic, strong) NSButton *autoStartCheckbox;
@property(nonatomic, strong) NSButton *startStopButton;
@property(nonatomic, strong) NSButton *reconnectButton;
@property(nonatomic, strong) NSTextField *connectionHintLabel;
@property(nonatomic, strong) NSTextField *bluetoothLabel;
@property(nonatomic, strong) NSTextField *tcpLabel;
@property(nonatomic, strong) NSTextField *clientLabel;
@property(nonatomic, strong) NSTextField *statsLabel;
@property(nonatomic, strong) NSTextView *logView;

@property(nonatomic, copy) NSString *configuredAddress;
@property(nonatomic, copy) NSString *configuredName;
@property(nonatomic) BluetoothRFCOMMChannelID configuredChannel;
@property(nonatomic) UInt32 configuredBaud;
@property(nonatomic) uint16_t configuredPort;

@property(nonatomic, strong) IOBluetoothDevice *device;
@property(nonatomic, strong) IOBluetoothRFCOMMChannel *channel;
@property(nonatomic) BOOL openingChannel;
@property(nonatomic) BOOL bridgeEnabled;
@property(nonatomic) NSUInteger connectionGeneration;
@property(nonatomic) NSUInteger connectionAttempts;
@property(nonatomic) unsigned long long bytesToDevice;
@property(nonatomic) unsigned long long bytesFromDevice;
@property(nonatomic, strong) NSDate *lastDroppedInputLogDate;
@property(nonatomic, strong) NSTimer *connectTimeoutTimer;
@property(nonatomic, strong) NSTimer *reconnectTimer;

@property(nonatomic) dispatch_queue_t tcpQueue;
@property(nonatomic) int listenFD;
@property(nonatomic) int clientFD;
@property(nonatomic) dispatch_source_t listenSource;
@property(nonatomic) dispatch_source_t clientReadSource;
@property(nonatomic) dispatch_source_t clientWriteSource;
@property(nonatomic, strong) NSMutableData *pendingTCPOutput;

@property(nonatomic, strong) NSFileHandle *logFile;
@property(nonatomic, copy) NSString *logDirectory;
@property(nonatomic, copy) NSString *logPath;
@end

@implementation BridgeController

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.listenFD = -1;
    self.clientFD = -1;
    self.tcpQueue = dispatch_queue_create("io.github.oahc-zhang.SPPConsoleBridge.tcp", DISPATCH_QUEUE_SERIAL);
    self.pendingTCPOutput = [NSMutableData data];

    [[NSUserDefaults standardUserDefaults] registerDefaults:@{
        kDefaultRFCOMMChannel: @1,
        kDefaultBaudRate: @9600,
        kDefaultTCPPort: @2610,
        kDefaultAutoStart: @YES
    }];

    [self prepareLogFile];
    [self buildWindow];
    [self loadSavedSettings];
    [self refreshPairedDevices:nil];

    [[[NSWorkspace sharedWorkspace] notificationCenter]
        addObserver:self
           selector:@selector(systemDidWake:)
               name:NSWorkspaceDidWakeNotification
             object:nil];

    [self log:@"SPP Console Bridge started. No console payload data is logged."];
    [NSApp activateIgnoringOtherApps:YES];
    [self.window makeKeyAndOrderFront:nil];

    NSString *savedAddress = [[NSUserDefaults standardUserDefaults] stringForKey:kDefaultDeviceAddress];
    if (savedAddress.length > 0 && self.autoStartCheckbox.state == NSControlStateValueOn) {
        [self performSelector:@selector(startStopBridge:) withObject:nil afterDelay:0.3];
    }
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    self.bridgeEnabled = NO;
    [self.connectTimeoutTimer invalidate];
    [self.reconnectTimer invalidate];
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
    [self.channel setDelegate:nil];
    [self.channel closeChannel];
    [self closeTCPResources];
    [self.logFile closeFile];
}

#pragma mark - Log management

- (void)prepareLogFile {
    self.logDirectory = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/SPPConsoleBridge"];
    self.logPath = [self.logDirectory stringByAppendingPathComponent:@"bridge.log"];
    [[NSFileManager defaultManager] createDirectoryAtPath:self.logDirectory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:self.logPath error:nil];
    if ([attributes fileSize] >= kMaxLogSize) [self rotateLogs];
    else [self openCurrentLogFile];
}

- (void)openCurrentLogFile {
    if (![[NSFileManager defaultManager] fileExistsAtPath:self.logPath]) {
        [[NSData data] writeToFile:self.logPath atomically:YES];
    }
    self.logFile = [NSFileHandle fileHandleForWritingAtPath:self.logPath];
    [self.logFile seekToEndOfFile];
}

- (void)rotateLogs {
    [self.logFile closeFile];
    self.logFile = nil;
    NSFileManager *manager = [NSFileManager defaultManager];
    NSString *oldest = [self.logPath stringByAppendingFormat:@".%ld", (long)kLogArchiveCount];
    [manager removeItemAtPath:oldest error:nil];
    for (NSInteger index = kLogArchiveCount - 1; index >= 1; index--) {
        NSString *source = [self.logPath stringByAppendingFormat:@".%ld", (long)index];
        NSString *target = [self.logPath stringByAppendingFormat:@".%ld", (long)(index + 1)];
        if ([manager fileExistsAtPath:source]) [manager moveItemAtPath:source toPath:target error:nil];
    }
    if ([manager fileExistsAtPath:self.logPath]) {
        [manager moveItemAtPath:self.logPath toPath:[self.logPath stringByAppendingString:@".1"] error:nil];
    }
    [self openCurrentLogFile];
}

- (void)log:(NSString *)message {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self log:message]; });
        return;
    }
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [formatter stringFromDate:[NSDate date]], message];

    [self.logView.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:line]];
    if (self.logView.string.length > 100000) {
        [self.logView.textStorage deleteCharactersInRange:NSMakeRange(0, self.logView.string.length - 80000)];
    }
    [self.logView scrollRangeToVisible:NSMakeRange(self.logView.string.length, 0)];

    @try {
        [self.logFile writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [self.logFile synchronizeFile];
        if ([self.logFile offsetInFile] >= kMaxLogSize) [self rotateLogs];
    } @catch (NSException *exception) {
        (void)exception;
    }
}

#pragma mark - User interface

- (NSTextField *)labelWithFrame:(NSRect)frame text:(NSString *)text {
    NSTextField *label = [[NSTextField alloc] initWithFrame:frame];
    label.editable = NO;
    label.bezeled = NO;
    label.drawsBackground = NO;
    label.selectable = YES;
    label.font = [NSFont systemFontOfSize:13.0];
    label.stringValue = text;
    return label;
}

- (NSTextField *)inputWithFrame:(NSRect)frame {
    NSTextField *field = [[NSTextField alloc] initWithFrame:frame];
    field.font = [NSFont systemFontOfSize:13.0];
    return field;
}

- (void)buildWindow {
    NSRect frame = NSMakeRect(0, 0, 760, 620);
    self.window = [[NSWindow alloc]
        initWithContentRect:frame
                  styleMask:(NSWindowStyleMaskTitled |
                             NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    self.window.title = @"SPP Console Bridge";
    [self.window center];
    NSView *content = self.window.contentView;

    NSTextField *title = [self labelWithFrame:NSMakeRect(24, 574, 712, 28)
                                         text:@"Bluetooth Classic SPP → Local TCP Console Bridge"];
    title.font = [NSFont boldSystemFontOfSize:18.0];
    [content addSubview:title];

    NSTextField *privacy = [self labelWithFrame:NSMakeRect(24, 548, 712, 22)
                                           text:@"Localhost only · No telemetry · Console payload is never logged"];
    privacy.textColor = [NSColor secondaryLabelColor];
    [content addSubview:privacy];

    [content addSubview:[self labelWithFrame:NSMakeRect(24, 505, 140, 24) text:@"Paired device:"]];
    self.devicePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(155, 502, 430, 28) pullsDown:NO];
    [content addSubview:self.devicePopup];
    self.refreshButton = [[NSButton alloc] initWithFrame:NSMakeRect(595, 500, 140, 32)];
    self.refreshButton.title = @"Refresh devices";
    self.refreshButton.bezelStyle = NSBezelStyleRounded;
    self.refreshButton.target = self;
    self.refreshButton.action = @selector(refreshPairedDevices:);
    [content addSubview:self.refreshButton];

    [content addSubview:[self labelWithFrame:NSMakeRect(24, 463, 125, 24) text:@"RFCOMM channel:"]];
    self.channelField = [self inputWithFrame:NSMakeRect(155, 460, 70, 26)];
    [content addSubview:self.channelField];

    [content addSubview:[self labelWithFrame:NSMakeRect(255, 463, 80, 24) text:@"Baud:"]];
    self.baudPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(325, 460, 120, 28) pullsDown:NO];
    [self.baudPopup addItemsWithTitles:@[@"1200", @"2400", @"4800", @"9600", @"19200", @"38400", @"57600", @"115200"]];
    [content addSubview:self.baudPopup];

    [content addSubview:[self labelWithFrame:NSMakeRect(475, 463, 80, 24) text:@"TCP port:"]];
    self.portField = [self inputWithFrame:NSMakeRect(550, 460, 90, 26)];
    [content addSubview:self.portField];

    self.autoStartCheckbox = [[NSButton alloc] initWithFrame:NSMakeRect(24, 421, 300, 26)];
    self.autoStartCheckbox.buttonType = NSButtonTypeSwitch;
    self.autoStartCheckbox.title = @"Auto-start last configuration";
    [content addSubview:self.autoStartCheckbox];

    self.connectionHintLabel = [self labelWithFrame:NSMakeRect(24, 389, 712, 22)
                                               text:@"Raw TCP client · Host 127.0.0.1 · Port shown above"];
    self.connectionHintLabel.textColor = [NSColor secondaryLabelColor];
    [content addSubview:self.connectionHintLabel];

    self.bluetoothLabel = [self labelWithFrame:NSMakeRect(24, 355, 712, 22) text:@"Bluetooth: stopped"];
    self.tcpLabel = [self labelWithFrame:NSMakeRect(24, 331, 712, 22) text:@"TCP listener: stopped"];
    self.clientLabel = [self labelWithFrame:NSMakeRect(24, 307, 712, 22) text:@"Terminal client: disconnected"];
    self.statsLabel = [self labelWithFrame:NSMakeRect(24, 283, 712, 22) text:@"Traffic: TX 0 B · RX 0 B · Attempts 0"];
    [content addSubview:self.bluetoothLabel];
    [content addSubview:self.tcpLabel];
    [content addSubview:self.clientLabel];
    [content addSubview:self.statsLabel];

    self.startStopButton = [[NSButton alloc] initWithFrame:NSMakeRect(24, 240, 125, 32)];
    self.startStopButton.title = @"Start bridge";
    self.startStopButton.bezelStyle = NSBezelStyleRounded;
    self.startStopButton.target = self;
    self.startStopButton.action = @selector(startStopBridge:);
    [content addSubview:self.startStopButton];

    self.reconnectButton = [[NSButton alloc] initWithFrame:NSMakeRect(160, 240, 125, 32)];
    self.reconnectButton.title = @"Reconnect now";
    self.reconnectButton.bezelStyle = NSBezelStyleRounded;
    self.reconnectButton.target = self;
    self.reconnectButton.action = @selector(forceReconnect:);
    self.reconnectButton.enabled = NO;
    [content addSubview:self.reconnectButton];

    NSButton *copyButton = [[NSButton alloc] initWithFrame:NSMakeRect(296, 240, 155, 32)];
    copyButton.title = @"Copy client settings";
    copyButton.bezelStyle = NSBezelStyleRounded;
    copyButton.target = self;
    copyButton.action = @selector(copyConnectionParameters:);
    [content addSubview:copyButton];

    NSButton *logButton = [[NSButton alloc] initWithFrame:NSMakeRect(462, 240, 110, 32)];
    logButton.title = @"Open logs";
    logButton.bezelStyle = NSBezelStyleRounded;
    logButton.target = self;
    logButton.action = @selector(openLogs:);
    [content addSubview:logButton];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(24, 24, 712, 200)];
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    self.logView = [[NSTextView alloc] initWithFrame:scroll.bounds];
    self.logView.editable = NO;
    self.logView.selectable = YES;
    self.logView.font = [NSFont monospacedSystemFontOfSize:11.0 weight:NSFontWeightRegular];
    self.logView.autoresizingMask = NSViewWidthSizable;
    scroll.documentView = self.logView;
    [content addSubview:scroll];
}

- (void)loadSavedSettings {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    self.channelField.integerValue = [defaults integerForKey:kDefaultRFCOMMChannel];
    self.portField.stringValue = [NSString stringWithFormat:@"%ld", (long)[defaults integerForKey:kDefaultTCPPort]];
    NSString *baud = [NSString stringWithFormat:@"%ld", (long)[defaults integerForKey:kDefaultBaudRate]];
    [self.baudPopup selectItemWithTitle:baud];
    self.autoStartCheckbox.state = [defaults boolForKey:kDefaultAutoStart] ? NSControlStateValueOn : NSControlStateValueOff;
    [self updateConnectionHint];
}

- (void)refreshPairedDevices:(id)sender {
    (void)sender;
    NSString *wantedAddress = [[NSUserDefaults standardUserDefaults] stringForKey:kDefaultDeviceAddress];
    if (self.devicePopup.selectedItem.representedObject) wantedAddress = self.devicePopup.selectedItem.representedObject;
    wantedAddress = NormalizeAddress(wantedAddress ?: @"");

    [self.devicePopup removeAllItems];
    NSArray *paired = [[IOBluetoothDevice pairedDevices]
        sortedArrayUsingComparator:^NSComparisonResult(IOBluetoothDevice *left, IOBluetoothDevice *right) {
            return [[left nameOrAddress] localizedCaseInsensitiveCompare:[right nameOrAddress]];
        }];

    NSInteger selectedIndex = -1;
    NSInteger likelySerialIndex = -1;
    for (IOBluetoothDevice *device in paired) {
        NSString *address = NormalizeAddress(device.addressString);
        NSString *name = CleanDisplayName(device.nameOrAddress ?: address);
        NSString *title = [NSString stringWithFormat:@"%@  (%@)", name, address];
        [self.devicePopup addItemWithTitle:title];
        self.devicePopup.lastItem.representedObject = address;
        NSInteger index = self.devicePopup.numberOfItems - 1;
        if ([address isEqualToString:wantedAddress]) selectedIndex = index;
        NSString *lowerName = name.lowercaseString;
        if ([lowerName containsString:@"spp"] || [lowerName containsString:@"serial"] ||
            [lowerName containsString:@"wf610"] || [lowerName containsString:@"hc-05"] ||
            [lowerName containsString:@"hc-06"]) {
            if (likelySerialIndex < 0) likelySerialIndex = index;
        }
    }

    if (self.devicePopup.numberOfItems == 0) {
        [self.devicePopup addItemWithTitle:@"No paired Bluetooth devices found"];
        self.devicePopup.enabled = NO;
        self.startStopButton.enabled = NO;
        [self log:@"No paired devices found. Pair the SPP adapter in macOS System Settings, then refresh."];
        return;
    }
    self.devicePopup.enabled = !self.bridgeEnabled;
    self.startStopButton.enabled = YES;
    if (selectedIndex >= 0) [self.devicePopup selectItemAtIndex:selectedIndex];
    else if (likelySerialIndex >= 0) [self.devicePopup selectItemAtIndex:likelySerialIndex];
    [self log:[NSString stringWithFormat:@"Loaded %ld paired Bluetooth device(s).", (long)paired.count]];
}

- (void)setSettingsEnabled:(BOOL)enabled {
    self.devicePopup.enabled = enabled;
    self.refreshButton.enabled = enabled;
    self.channelField.enabled = enabled;
    self.baudPopup.enabled = enabled;
    self.portField.enabled = enabled;
    self.autoStartCheckbox.enabled = enabled;
    self.reconnectButton.enabled = !enabled;
}

- (void)updateConnectionHint {
    NSInteger port = self.bridgeEnabled ? self.configuredPort : self.portField.integerValue;
    self.connectionHintLabel.stringValue = [NSString stringWithFormat:
        @"Raw TCP client · Host 127.0.0.1 · Port %ld", (long)port];
}

- (void)updateStats {
    self.statsLabel.stringValue = [NSString stringWithFormat:
        @"Traffic: TX %llu B · RX %llu B · Attempts %lu",
        self.bytesToDevice, self.bytesFromDevice, (unsigned long)self.connectionAttempts];
}

- (BOOL)captureAndValidateSettings {
    NSString *address = self.devicePopup.selectedItem.representedObject;
    NSInteger channel = self.channelField.integerValue;
    NSInteger baud = self.baudPopup.selectedItem.title.integerValue;
    NSInteger port = self.portField.integerValue;
    if (address.length == 0) {
        [self log:@"Cannot start: select a paired Bluetooth device."];
        return NO;
    }
    if (channel < 1 || channel > 30) {
        [self log:@"Cannot start: RFCOMM channel must be between 1 and 30."];
        return NO;
    }
    if (port < 1024 || port > 65535) {
        [self log:@"Cannot start: TCP port must be between 1024 and 65535."];
        return NO;
    }
    self.configuredAddress = NormalizeAddress(address);
    NSString *title = self.devicePopup.selectedItem.title;
    NSRange separator = [title rangeOfString:@"  ("];
    self.configuredName = separator.location == NSNotFound ? title : [title substringToIndex:separator.location];
    self.configuredChannel = (BluetoothRFCOMMChannelID)channel;
    self.configuredBaud = (UInt32)baud;
    self.configuredPort = (uint16_t)port;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:self.configuredAddress forKey:kDefaultDeviceAddress];
    [defaults setInteger:channel forKey:kDefaultRFCOMMChannel];
    [defaults setInteger:baud forKey:kDefaultBaudRate];
    [defaults setInteger:port forKey:kDefaultTCPPort];
    [defaults setBool:(self.autoStartCheckbox.state == NSControlStateValueOn) forKey:kDefaultAutoStart];
    return YES;
}

#pragma mark - Bridge lifecycle

- (void)startStopBridge:(id)sender {
    (void)sender;
    if (self.bridgeEnabled) {
        self.bridgeEnabled = NO;
        [self.reconnectTimer invalidate];
        [self resetBluetoothConnectionAndRetry:NO];
        [self closeTCPResources];
        self.startStopButton.title = @"Start bridge";
        self.tcpLabel.stringValue = @"TCP listener: stopped";
        self.clientLabel.stringValue = @"Terminal client: disconnected";
        [self setSettingsEnabled:YES];
        [self log:@"Bridge stopped."];
        return;
    }

    if (![self captureAndValidateSettings]) return;
    self.bridgeEnabled = YES;
    self.connectionAttempts = 0;
    self.bytesToDevice = 0;
    self.bytesFromDevice = 0;
    [self updateStats];
    [self updateConnectionHint];
    [self setSettingsEnabled:NO];
    self.startStopButton.title = @"Stop bridge";
    [self log:[NSString stringWithFormat:
        @"Starting bridge: device=%@ (%@), RFCOMM=%u, baud=%u, TCP=127.0.0.1:%u.",
        self.configuredName, self.configuredAddress, self.configuredChannel,
        self.configuredBaud, self.configuredPort]];
    [self startTCPListener];
    [self scheduleReconnectAfter:0.2 reason:@"Initial connection"];
}

- (void)forceReconnect:(id)sender {
    (void)sender;
    if (!self.bridgeEnabled) return;
    [self log:@"Manual reconnect requested."];
    [self resetBluetoothConnectionAndRetry:YES];
}

- (void)systemDidWake:(NSNotification *)notification {
    (void)notification;
    if (!self.bridgeEnabled) return;
    [self log:@"Mac wake detected; rebuilding Bluetooth link."];
    [self resetBluetoothConnectionAndRetry:YES];
}

- (void)scheduleReconnectAfter:(NSTimeInterval)delay reason:(NSString *)reason {
    if (!self.bridgeEnabled) return;
    [self.reconnectTimer invalidate];
    self.reconnectTimer = [NSTimer scheduledTimerWithTimeInterval:delay
                                                          target:self
                                                        selector:@selector(reconnectTimerFired:)
                                                        userInfo:nil
                                                         repeats:NO];
    if (reason.length > 0) [self log:[NSString stringWithFormat:@"%@; retry in %.0f second(s).", reason, delay]];
}

- (void)reconnectTimerFired:(NSTimer *)timer {
    (void)timer;
    [self connectBluetooth];
}

- (void)connectBluetooth {
    if (!self.bridgeEnabled || self.openingChannel || [self.channel isOpen]) return;
    self.device = [IOBluetoothDevice deviceWithAddressString:self.configuredAddress];
    if (!self.device) {
        self.bluetoothLabel.stringValue = @"Bluetooth: unable to create device object";
        [self scheduleReconnectAfter:kReconnectDelay reason:@"Device object unavailable"];
        return;
    }
    if (![self.device isPaired]) {
        self.bluetoothLabel.stringValue = @"Bluetooth: device is not paired";
        [self scheduleReconnectAfter:5.0 reason:@"Pairing record not found"];
        return;
    }

    self.openingChannel = YES;
    self.connectionGeneration += 1;
    self.connectionAttempts += 1;
    [self updateStats];
    NSUInteger generation = self.connectionGeneration;
    self.bluetoothLabel.stringValue = [NSString stringWithFormat:@"Bluetooth: connecting to %@…", self.configuredName];
    [self log:[NSString stringWithFormat:@"Opening RFCOMM channel %u directly.", self.configuredChannel]];

    IOBluetoothRFCOMMChannel *candidate = nil;
    IOReturn result = [self.device openRFCOMMChannelAsync:&candidate
                                            withChannelID:self.configuredChannel
                                                 delegate:self];
    self.channel = candidate;
    if (result != kIOReturnSuccess) {
        self.openingChannel = NO;
        self.channel = nil;
        self.bluetoothLabel.stringValue = [NSString stringWithFormat:@"Bluetooth: request failed %@", IOReturnDescription(result)];
        [self scheduleReconnectAfter:kReconnectDelay reason:@"RFCOMM request rejected"];
        return;
    }

    [self.connectTimeoutTimer invalidate];
    self.connectTimeoutTimer = [NSTimer scheduledTimerWithTimeInterval:kConnectTimeout
                                                               repeats:NO
                                                                 block:^(NSTimer *timer) {
        (void)timer;
        if (self.openingChannel && generation == self.connectionGeneration) {
            [self log:@"RFCOMM connection timed out; clearing stale link."];
            [self resetBluetoothConnectionAndRetry:YES];
        }
    }];
}

- (void)resetBluetoothConnectionAndRetry:(BOOL)retry {
    self.connectionGeneration += 1;
    self.openingChannel = NO;
    [self.connectTimeoutTimer invalidate];
    self.connectTimeoutTimer = nil;
    IOBluetoothRFCOMMChannel *oldChannel = self.channel;
    self.channel = nil;
    [oldChannel setDelegate:nil];
    [oldChannel closeChannel];
    if ([self.device isConnected]) [self.device closeConnection];
    self.bluetoothLabel.stringValue = retry ? @"Bluetooth: disconnected, waiting to retry" : @"Bluetooth: stopped";
    if (retry) [self scheduleReconnectAfter:kReconnectDelay reason:@"Bluetooth link cleared"];
}

#pragma mark - RFCOMM data

- (void)sendToBluetooth:(NSData *)data {
    IOBluetoothRFCOMMChannel *activeChannel = self.channel;
    if (!self.bridgeEnabled || ![activeChannel isOpen]) {
        if (!self.lastDroppedInputLogDate || [[NSDate date] timeIntervalSinceDate:self.lastDroppedInputLogDate] >= 10.0) {
            self.lastDroppedInputLogDate = [NSDate date];
            [self log:@"Terminal input dropped because Bluetooth is disconnected."];
        }
        return;
    }
    NSUInteger offset = 0;
    NSUInteger mtu = [activeChannel getMTU];
    if (mtu == 0) mtu = 127;
    while (offset < data.length) {
        NSUInteger chunkLength = MIN(MIN(mtu, (NSUInteger)UINT16_MAX), data.length - offset);
        void *bytes = (void *)((const uint8_t *)data.bytes + offset);
        IOReturn result = [activeChannel writeSync:bytes length:(UInt16)chunkLength];
        if (result != kIOReturnSuccess) {
            [self log:[NSString stringWithFormat:@"RFCOMM write failed %@.", IOReturnDescription(result)]];
            [self resetBluetoothConnectionAndRetry:YES];
            return;
        }
        offset += chunkLength;
        self.bytesToDevice += chunkLength;
    }
    [self updateStats];
}

- (void)rfcommChannelOpenComplete:(IOBluetoothRFCOMMChannel *)rfcommChannel status:(IOReturn)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.bridgeEnabled || (self.channel && rfcommChannel != self.channel)) {
            [rfcommChannel setDelegate:nil];
            [rfcommChannel closeChannel];
            return;
        }
        [self.connectTimeoutTimer invalidate];
        self.connectTimeoutTimer = nil;
        self.openingChannel = NO;
        if (error != kIOReturnSuccess) {
            self.channel = nil;
            self.bluetoothLabel.stringValue = [NSString stringWithFormat:@"Bluetooth: connection failed %@", IOReturnDescription(error)];
            [self scheduleReconnectAfter:kReconnectDelay reason:@"RFCOMM open failed"];
            return;
        }

        self.channel = rfcommChannel;
        IOReturn serialResult = [rfcommChannel setSerialParameters:self.configuredBaud
                                                         dataBits:8
                                                           parity:kBluetoothRFCOMMParityTypeNoParity
                                                         stopBits:1];
        BOOL basebandConnected = [self.device isConnected];
        BluetoothConnectionHandle handle = self.device.connectionHandle;
        BOOL channelOpen = [rfcommChannel isOpen];
        BluetoothRFCOMMMTU mtu = [rfcommChannel getMTU];
        if (!basebandConnected || !channelOpen || handle == 0x0FFF) {
            [self log:[NSString stringWithFormat:
                @"Inconsistent success state: baseband=%@ handle=%u channelOpen=%@; retrying.",
                basebandConnected ? @"YES" : @"NO", handle, channelOpen ? @"YES" : @"NO"]];
            [self resetBluetoothConnectionAndRetry:YES];
            return;
        }
        self.bluetoothLabel.stringValue = [NSString stringWithFormat:
            @"Bluetooth: connected to %@ (RFCOMM %u)", self.configuredName, self.configuredChannel];
        [self log:[NSString stringWithFormat:
            @"RFCOMM connected: baseband=YES handle=%u MTU=%u serial=%@.",
            handle, mtu, IOReturnDescription(serialResult)]];
    });
}

- (void)rfcommChannelData:(IOBluetoothRFCOMMChannel *)rfcommChannel
                     data:(void *)dataPointer
                   length:(size_t)dataLength {
    if (rfcommChannel != self.channel || dataLength == 0) return;
    NSData *data = [NSData dataWithBytes:dataPointer length:dataLength];
    [self sendToTCPClient:data];
    dispatch_async(dispatch_get_main_queue(), ^{
        self.bytesFromDevice += dataLength;
        [self updateStats];
    });
}

- (void)rfcommChannelClosed:(IOBluetoothRFCOMMChannel *)rfcommChannel {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (rfcommChannel != self.channel) return;
        self.channel = nil;
        self.openingChannel = NO;
        self.bluetoothLabel.stringValue = @"Bluetooth: connection closed";
        [self scheduleReconnectAfter:kReconnectDelay reason:@"RFCOMM disconnected"];
    });
}

#pragma mark - Local TCP server

- (void)startTCPListener {
    uint16_t port = self.configuredPort;
    dispatch_async(self.tcpQueue, ^{
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0) {
            [self reportListenerFailure:[NSString stringWithFormat:@"socket() failed: %s", strerror(errno)]];
            return;
        }
        int yes = 1;
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
        fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);

        struct sockaddr_in address = {0};
        address.sin_len = sizeof(address);
        address.sin_family = AF_INET;
        address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        address.sin_port = htons(port);
        if (bind(fd, (struct sockaddr *)&address, sizeof(address)) != 0 || listen(fd, 4) != 0) {
            NSString *error = [NSString stringWithFormat:@"Cannot listen on 127.0.0.1:%u: %s", port, strerror(errno)];
            close(fd);
            [self reportListenerFailure:error];
            return;
        }

        self.listenFD = fd;
        self.listenSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, self.tcpQueue);
        dispatch_source_set_event_handler(self.listenSource, ^{ [self acceptTCPClients]; });
        dispatch_source_set_cancel_handler(self.listenSource, ^{ close(fd); });
        dispatch_resume(self.listenSource);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.tcpLabel.stringValue = [NSString stringWithFormat:@"TCP listener: 127.0.0.1:%u", port];
            [self log:[NSString stringWithFormat:@"TCP listener started on localhost:%u.", port]];
        });
    });
}

- (void)reportListenerFailure:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.tcpLabel.stringValue = @"TCP listener: failed";
        [self log:message];
        self.bridgeEnabled = NO;
        [self.reconnectTimer invalidate];
        [self resetBluetoothConnectionAndRetry:NO];
        self.startStopButton.title = @"Start bridge";
        [self setSettingsEnabled:YES];
    });
}

- (void)acceptTCPClients {
    while (YES) {
        int fd = accept(self.listenFD, NULL, NULL);
        if (fd < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK) return;
            [self log:[NSString stringWithFormat:@"accept() failed: %s", strerror(errno)]];
            return;
        }
        int yes = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
        fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
        [self replaceTCPClientWithFD:fd];
    }
}

- (void)replaceTCPClientWithFD:(int)fd {
    if (self.clientFD >= 0) [self closeTCPClientMatching:self.clientFD reason:@"Previous terminal client replaced"];
    self.clientFD = fd;
    [self.pendingTCPOutput setLength:0];
    self.clientReadSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, self.tcpQueue);
    dispatch_source_set_event_handler(self.clientReadSource, ^{ [self readFromTCPClient:fd]; });
    dispatch_source_set_cancel_handler(self.clientReadSource, ^{ close(fd); });
    dispatch_resume(self.clientReadSource);
    dispatch_async(dispatch_get_main_queue(), ^{
        self.clientLabel.stringValue = @"Terminal client: connected";
        [self log:@"Local terminal client connected."];
    });
}

- (void)readFromTCPClient:(int)fd {
    uint8_t buffer[4096];
    while (self.clientFD == fd) {
        ssize_t length = recv(fd, buffer, sizeof(buffer), 0);
        if (length > 0) {
            NSData *data = [NSData dataWithBytes:buffer length:(NSUInteger)length];
            dispatch_async(dispatch_get_main_queue(), ^{ [self sendToBluetooth:data]; });
            continue;
        }
        if (length == 0) {
            [self closeTCPClientMatching:fd reason:@"Local terminal client disconnected"];
            return;
        }
        if (errno == EAGAIN || errno == EWOULDBLOCK) return;
        [self closeTCPClientMatching:fd reason:[NSString stringWithFormat:@"Local client error: %s", strerror(errno)]];
        return;
    }
}

- (void)closeTCPClientMatching:(int)fd reason:(NSString *)reason {
    if (self.clientFD != fd) return;
    if (self.clientWriteSource) {
        dispatch_source_cancel(self.clientWriteSource);
        self.clientWriteSource = nil;
    }
    if (self.clientReadSource) {
        dispatch_source_cancel(self.clientReadSource);
        self.clientReadSource = nil;
    } else {
        close(fd);
    }
    self.clientFD = -1;
    [self.pendingTCPOutput setLength:0];
    dispatch_async(dispatch_get_main_queue(), ^{
        self.clientLabel.stringValue = @"Terminal client: disconnected";
        [self log:reason];
    });
}

- (void)sendToTCPClient:(NSData *)data {
    dispatch_async(self.tcpQueue, ^{
        if (self.clientFD < 0 || data.length == 0) return;
        [self.pendingTCPOutput appendData:data];
        [self flushTCPOutput];
    });
}

- (void)flushTCPOutput {
    if (self.clientFD < 0 || self.pendingTCPOutput.length == 0) return;
    int fd = self.clientFD;
    while (self.pendingTCPOutput.length > 0 && self.clientFD == fd) {
        ssize_t sent = send(fd, self.pendingTCPOutput.bytes, self.pendingTCPOutput.length, 0);
        if (sent > 0) {
            [self.pendingTCPOutput replaceBytesInRange:NSMakeRange(0, (NSUInteger)sent) withBytes:NULL length:0];
            continue;
        }
        if (sent < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            [self ensureTCPWriteSourceForFD:fd];
            return;
        }
        [self closeTCPClientMatching:fd reason:[NSString stringWithFormat:@"Local client send failed: %s", strerror(errno)]];
        return;
    }
    if (self.pendingTCPOutput.length == 0 && self.clientWriteSource) {
        dispatch_source_cancel(self.clientWriteSource);
        self.clientWriteSource = nil;
    }
}

- (void)ensureTCPWriteSourceForFD:(int)fd {
    if (self.clientWriteSource || self.clientFD != fd) return;
    self.clientWriteSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_WRITE, fd, 0, self.tcpQueue);
    dispatch_source_set_event_handler(self.clientWriteSource, ^{ [self flushTCPOutput]; });
    dispatch_resume(self.clientWriteSource);
}

- (void)closeTCPResources {
    dispatch_sync(self.tcpQueue, ^{
        if (self.clientFD >= 0) [self closeTCPClientMatching:self.clientFD reason:@"Bridge stopped"];
        if (self.listenSource) {
            dispatch_source_cancel(self.listenSource);
            self.listenSource = nil;
            self.listenFD = -1;
        } else if (self.listenFD >= 0) {
            close(self.listenFD);
            self.listenFD = -1;
        }
    });
}

#pragma mark - Utility actions

- (void)copyConnectionParameters:(id)sender {
    (void)sender;
    NSInteger port = self.bridgeEnabled ? self.configuredPort : self.portField.integerValue;
    NSString *parameters = [NSString stringWithFormat:@"Protocol: Raw\nHostname: 127.0.0.1\nPort: %ld", (long)port];
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:parameters forType:NSPasteboardTypeString];
    [self log:@"Terminal client settings copied."];
}

- (void)openLogs:(id)sender {
    (void)sender;
    [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:self.logDirectory]];
}

@end


int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;
    @autoreleasepool {
        NSApplication *application = [NSApplication sharedApplication];
        BridgeController *delegate = [[BridgeController alloc] init];
        application.delegate = delegate;
        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        [application run];
    }
    return 0;
}
