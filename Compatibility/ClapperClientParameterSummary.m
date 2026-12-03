// SPDX-License-Identifier: GPL-3.0-or-later
#import "ClapperClientParameterSummary.h"

NSDictionary<NSString *, id> *PCClientParameterSummary(NSURLRequest *request, NSString *expectedVersion,
                                                       NSString *expectedBuild) {
    @autoreleasepool {
        NSMutableDictionary *summary = [@{@"uaPresent":@NO, @"uaFormat":@"absent",
            @"osKnown":@NO, @"os":@"other", @"deviceKnown":@NO, @"device":@"other",
            @"appVersionKnown":@NO, @"appVersionMatches":@NO, @"foregroundKnown":@NO, @"foreground":@NO} mutableCopy];
        @try {
            if (![request isKindOfClass:NSURLRequest.class]) return [summary copy];
            NSString *header = [request valueForHTTPHeaderField:@"X-FM-UA"];
            if (header == nil) return [summary copy];
            summary[@"uaPresent"] = @YES;
            summary[@"uaFormat"] = @"opaque";
            if (![header isKindOfClass:NSString.class] || header.length == 0) return [summary copy];
            if (header.length > 8192 || [header lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 8192) {
                summary[@"uaFormat"] = @"over_limit";
                return [summary copy];
            }
            // Verified in Clapper 14.6.1: emitters 0x102dbeb84/0x102dbf508
            // append %@:%@ with comma separators. Constructor 0x102f76330
            // supplies os/device/app_version and fb=f|b, without URL encoding.
            NSArray<NSString *> *pairs = [header componentsSeparatedByString:@","];
            if (pairs.count > 64) { summary[@"uaFormat"] = @"over_limit"; return [summary copy]; }
            NSMutableDictionary<NSString *, NSString *> *known = [NSMutableDictionary new];
            for (NSString *pair in pairs) {
                NSRange separator = [pair rangeOfString:@":"];
                if (separator.location == NSNotFound || separator.location == 0) return [summary copy];
                NSString *key = [pair substringToIndex:separator.location];
                if (![@[@"os", @"device", @"app_version", @"fb"] containsObject:key]) continue;
                if (known[key] != nil) return [summary copy];
                NSString *value = [pair substringFromIndex:separator.location + 1];
                if (value.length > 128 || [value rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound)
                    return [summary copy];
                known[key] = value;
            }
            if (known.count == 0) return [summary copy];
            summary[@"uaFormat"] = @"pairs";
            NSString *os = known[@"os"].lowercaseString;
            if (os != nil) {
                summary[@"osKnown"] = @YES;
                summary[@"os"] = [os isEqualToString:@"ios"] ? @"iOS" :
                    ([@[@"mac", @"macos", @"osx"] containsObject:os] ? @"mac" : @"other");
            }
            NSString *device = known[@"device"].lowercaseString;
            if (device != nil) {
                summary[@"deviceKnown"] = @YES;
                summary[@"device"] = [device hasPrefix:@"iphone"] ? @"iPhone" : [device hasPrefix:@"ipad"] ? @"iPad" :
                    ([device hasPrefix:@"mac"] || [device hasPrefix:@"imac"]) ? @"Mac" :
                    ([@[@"arm64", @"arm64e"] containsObject:device] ? @"arm64" : @"other");
            }
            NSString *version = known[@"app_version"];
            if (version != nil && [expectedVersion isKindOfClass:NSString.class] && expectedVersion.length <= 128 &&
                [expectedBuild isKindOfClass:NSString.class] && expectedBuild.length <= 128) {
                // Constructor 0x102f76764..0x102f767f0: shortVersion(build).
                NSString *expected = [NSString stringWithFormat:@"%@(%@)", expectedVersion, expectedBuild];
                summary[@"appVersionKnown"] = @YES;
                summary[@"appVersionMatches"] = @([version isEqualToString:expected]);
            }
            NSString *fb = known[@"fb"];
            if ([fb isEqualToString:@"f"] || [fb isEqualToString:@"b"]) {
                summary[@"foregroundKnown"] = @YES;
                summary[@"foreground"] = @([fb isEqualToString:@"f"]);
            }
        } @catch (__unused NSException *exception) {
            // Fixed metadata only, even if an opaque request subclass throws.
            return @{@"uaPresent":@NO, @"uaFormat":@"opaque", @"osKnown":@NO, @"os":@"other",
                @"deviceKnown":@NO, @"device":@"other", @"appVersionKnown":@NO,
                @"appVersionMatches":@NO, @"foregroundKnown":@NO, @"foreground":@NO};
        }
        return [summary copy];
    }
}
