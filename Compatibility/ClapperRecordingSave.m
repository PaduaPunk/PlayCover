// SPDX-License-Identifier: GPL-3.0-or-later
#import "ClapperRecordingSave.h"
#import <errno.h>

static NSError *PCRecordingSaveError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"io.playcover.clapper.recording" code:code userInfo:@{NSLocalizedDescriptionKey:message}];
}
NSDictionary *PCRecordingDestinationState(NSURL *url) {
    if (!url.isFileURL) return nil;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *failure = nil;
    NSDictionary *attributes = [[NSFileManager new] attributesOfItemAtPath:url.path error:&failure];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (attributes == nil) {
        BOOL absent = ([failure.domain isEqualToString:NSCocoaErrorDomain] && failure.code == NSFileReadNoSuchFileError) ||
            ([failure.domain isEqualToString:NSPOSIXErrorDomain] && failure.code == ENOENT);
        return absent ? @{} : nil;
    }
    return @{ @"size": attributes[NSFileSize] ?: @0,
        @"modified": attributes[NSFileModificationDate] ?: NSDate.distantPast,
        @"inode": attributes[NSFileSystemFileNumber] ?: @0,
        @"device": attributes[NSFileSystemNumber] ?: @0,
        @"type": attributes[NSFileType] ?: @"" };
}
BOOL PCSaveCompletedRecording(NSURL *source, NSURL *destination, NSDictionary *expectedState, NSError **error) {
    if (!source.isFileURL || !destination.isFileURL || expectedState == nil ||
        [source.URLByStandardizingPath isEqual:destination.URLByStandardizingPath]) {
        if (error != NULL) *error = PCRecordingSaveError(35, @"No se pudo comprobar la ubicación elegida. Vuelve a seleccionarla.");
        return NO;
    }
    NSFileManager *manager = [NSFileManager new];
    NSDictionary *sourceAttributes = [manager attributesOfItemAtPath:source.path error:NULL];
    if (![sourceAttributes[NSFileType] isEqual:NSFileTypeRegular] || [sourceAttributes[NSFileSize] unsignedLongLongValue] == 0 ||
        (expectedState.count > 0 && ![expectedState[@"type"] isEqual:NSFileTypeRegular])) {
        if (error != NULL) *error = PCRecordingSaveError(36, @"El archivo no está disponible para guardarlo. La grabación original se conserva.");
        return NO;
    }
    BOOL scoped = [destination startAccessingSecurityScopedResource];
    __block NSError *failure = nil;
    __block BOOL saved = NO;
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    NSError *coordinationError = nil;
    [coordinator coordinateWritingItemAtURL:destination options:NSFileCoordinatorWritingForReplacing error:&coordinationError byAccessor:^(NSURL *chosenURL) {
        NSDictionary *current = PCRecordingDestinationState(chosenURL);
        if (current == nil || ![current isEqualToDictionary:expectedState]) {
            failure = PCRecordingSaveError(30, @"El archivo de destino cambió durante la grabación. Elige otra ubicación.");
            return;
        }
        if (expectedState.count == 0) {
            // Save panels grant the FILE, not permission to create arbitrary
            // siblings in its directory. copyItem refuses an existing target.
            if (![manager copyItemAtURL:source toURL:chosenURL error:NULL]) {
                failure = PCRecordingSaveError(31, @"No se pudo escribir en el archivo elegido. La grabación sigue pendiente para guardarla en otra ubicación.");
                return;
            }
            saved = YES;
            return;
        }
        NSURL *replacementDirectory = [manager URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask
            appropriateForURL:chosenURL create:YES error:NULL];
        if (replacementDirectory == nil) {
            failure = PCRecordingSaveError(37, @"No se pudo preparar un reemplazo seguro. La grabación y el archivo anterior se conservan.");
            return;
        }
        NSURL *staged = [replacementDirectory URLByAppendingPathComponent:@"recording.mp4"];
        if (![manager copyItemAtURL:source toURL:staged error:NULL]) {
            failure = PCRecordingSaveError(31, @"No se pudo preparar el archivo para guardarlo. La grabación sigue pendiente.");
        } else if (![(PCRecordingDestinationState(chosenURL) ?: @{}) isEqualToDictionary:expectedState]) {
            failure = PCRecordingSaveError(34, @"El archivo de destino cambió mientras se guardaba la grabación. Elige otra ubicación.");
        } else if (![manager replaceItemAtURL:chosenURL withItemAtURL:staged backupItemName:nil options:0 resultingItemURL:NULL error:NULL]) {
            failure = PCRecordingSaveError(32, @"No se pudo reemplazar el archivo elegido. La grabación original sigue pendiente.");
        } else {
            saved = YES;
        }
        [manager removeItemAtURL:replacementDirectory error:NULL];
    }];
    if (scoped) [destination stopAccessingSecurityScopedResource];
    if (!saved && error != NULL) *error = failure ?: PCRecordingSaveError(38,
        @"No se pudo acceder al archivo elegido. La grabación sigue pendiente; vuelve a elegir dónde guardarla.");
    return saved;
}
