/*
 * NSURLDownload: a load written to a file, over NSURLConnection.  Order, names and errors as recorded from macOS 26.7.2 (framework/test/urltest.m,
 * section "download").  Not here: resume data (none is made) and decoding of MacBinary, BinHex and gzip files.  BSD-2-Clause.
 */
#import "URLInternal.h"
#import <CFNetwork/CFNetwork.h>
#include <unistd.h>
#import <objc/runtime.h>

/* the SDK does not declare the delegate's methods for passwords */
@interface NSObject (CFNDownloadDelegate)
- (void)download:(NSURLDownload *)download willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (void)download:(NSURLDownload *)download didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (BOOL)download:(NSURLDownload *)download canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)space;
@end

@interface NSURLDownload () {
@public
	NSURLRequest *_request;
	id _delegate;			/* kept until the end */
	NSURLConnection *_connection;
	NSURLResponse *_response;
	NSString *_wanted, *_path;	/* the destination the delegate named, and the file there is */
	NSFileHandle *_file;
	BOOL _overwrite, _deletes, _over, _decided;
}
@end

@implementation NSURLDownload

+ (BOOL)canResumeDownloadDecodedWithEncodingMIMEType:(NSString *)type
{
	return [type isEqual:@"application/macbinary"] || [type isEqual:@"application/mac-binhex40"];
}

- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate
{
	if ((self = [super init])) {
		_request = [request copy];
		_delegate = delegate;
		_deletes = YES;
		_connection = [[NSURLConnection alloc] initWithRequest:request delegate:self startImmediately:NO];
		/* on the run loop, before the connection's own first call */
		CFRunLoopRef loop = CFRunLoopGetCurrent();
		CFRunLoopPerformBlock(loop, kCFRunLoopDefaultMode, ^{
			if (!self->_over && [self->_delegate respondsToSelector:@selector(downloadDidBegin:)])
				[self->_delegate downloadDidBegin:self];
		});
		CFRunLoopWakeUp(loop);
		[_connection start];
	}
	return self;
}
- (instancetype)initWithResumeData:(NSData *)data delegate:(id)delegate path:(NSString *)path { return nil; }

- (NSURLRequest *)request { return _request; }
- (NSData *)resumeData { return nil; }
- (BOOL)deletesFileUponFailure { return _deletes; }
- (void)setDeletesFileUponFailure:(BOOL)deletes { _deletes = deletes; }
- (void)setDestination:(NSString *)path allowOverwrite:(BOOL)overwrite
{
	_wanted = [path copy];
	_overwrite = overwrite;
}

- (void)_cfnEnd
{
	_over = YES;
	[_file closeFile];
	_file = nil;
	_delegate = nil;
	_connection = nil;
}
- (void)_cfnRemove
{
	if (_deletes && _path)
		unlink(_path.fileSystemRepresentation);
}
- (void)cancel
{
	if (_over)
		return;
	[_connection cancel];
	[self _cfnRemove];
	[self _cfnEnd];
}
- (void)_cfnFail:(NSError *)error
{
	id delegate = _delegate;
	[self _cfnRemove];
	[self _cfnEnd];
	if ([delegate respondsToSelector:@selector(download:didFailWithError:)])
		[delegate download:self didFailWithError:error];
}

/* the file is made when the first bytes are there: the delegate names it, or it goes to the temporary folder */
- (BOOL)_cfnMakeFile
{
	if (_decided)
		return _file != nil;
	_decided = YES;
	if ([_delegate respondsToSelector:@selector(download:decideDestinationWithSuggestedFilename:)])
		[_delegate download:self decideDestinationWithSuggestedFilename:_response.suggestedFilename];
	if (_over)
		return NO;
	NSFileManager *files = NSFileManager.defaultManager;
	NSString *path = _wanted;
	if (!path)
		path = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID.UUID.UUIDString substringToIndex:8] lowercaseString]];
	else if (!_overwrite) {
		NSString *extension = path.pathExtension, *stem = path.stringByDeletingPathExtension;
		for (int i = 1; [files fileExistsAtPath:path]; i++) {
			path = [NSString stringWithFormat:@"%@-%d", stem, i];
			if (extension.length)
				path = [path stringByAppendingPathExtension:extension];
		}
	}
	if ([files createFileAtPath:path contents:[NSData data] attributes:nil])
		_file = [NSFileHandle fileHandleForWritingAtPath:path];
	if (!_file) {
		[_connection cancel];
		[self _cfnFail:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotCreateFile userInfo:nil]];
		return NO;
	}
	_path = path;
	if ([_delegate respondsToSelector:@selector(download:didCreateDestination:)])
		[_delegate download:self didCreateDestination:path];
	return !_over;
}

- (NSURLRequest *)connection:(NSURLConnection *)connection willSendRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)response
{
	NSURLRequest *chosen = request;
	if ([_delegate respondsToSelector:@selector(download:willSendRequest:redirectResponse:)])
		chosen = [_delegate download:self willSendRequest:request redirectResponse:response];
	return chosen ?: request;	/* a redirect is followed whatever is answered */
}
- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response
{
	if ([response respondsToSelector:@selector(statusCode)] && ((NSHTTPURLResponse *)response).statusCode >= 400) {
		NSURL *url = response.URL;
		[_connection cancel];
		[self _cfnFail:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorFileDoesNotExist userInfo:@{NSURLErrorFailingURLErrorKey: url,
			NSURLErrorFailingURLStringErrorKey: url.absoluteString, NSLocalizedDescriptionKey: @"The requested URL was not found on this server.",
			NSUnderlyingErrorKey: [NSError errorWithDomain:(__bridge NSString *)kCFErrorDomainCFNetwork code:NSURLErrorFileDoesNotExist userInfo:nil]}]];
		return;
	}
	_response = response;
	if ([_delegate respondsToSelector:@selector(download:didReceiveResponse:)])
		[_delegate download:self didReceiveResponse:response];
	/* plain text is looked at before it is named: the delegate hears of no bytes first */
	if (!_over && [response.MIMEType isEqual:@"text/plain"] && [_delegate respondsToSelector:@selector(download:didReceiveDataOfLength:)])
		[_delegate download:self didReceiveDataOfLength:0];
}
- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)data
{
	if (_over || ![self _cfnMakeFile])
		return;
	[_file writeData:data];
	if ([_delegate respondsToSelector:@selector(download:didReceiveDataOfLength:)])
		[_delegate download:self didReceiveDataOfLength:data.length];
}
- (void)connectionDidFinishLoading:(NSURLConnection *)connection
{
	if (_over || ![self _cfnMakeFile])
		return;
	id delegate = _delegate;
	[self _cfnEnd];
	if ([delegate respondsToSelector:@selector(downloadDidFinish:)])
		[delegate downloadDidFinish:self];
}
- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error
{
	if (!_over)
		[self _cfnFail:error];
}

/* passwords: the delegate's own methods, if it has any */
- (BOOL)respondsToSelector:(SEL)selector
{
	if (sel_isEqual(selector, @selector(connection:willSendRequestForAuthenticationChallenge:)))
		return [_delegate respondsToSelector:@selector(download:willSendRequestForAuthenticationChallenge:)];
	if (sel_isEqual(selector, @selector(connection:didReceiveAuthenticationChallenge:)))
		return [_delegate respondsToSelector:@selector(download:didReceiveAuthenticationChallenge:)];
	if (sel_isEqual(selector, @selector(connection:canAuthenticateAgainstProtectionSpace:)))
		return [_delegate respondsToSelector:@selector(download:canAuthenticateAgainstProtectionSpace:)];
	return [super respondsToSelector:selector];
}
- (void)connection:(NSURLConnection *)connection willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
{
	[_delegate download:self willSendRequestForAuthenticationChallenge:challenge];
}
- (void)connection:(NSURLConnection *)connection didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
{
	[_delegate download:self didReceiveAuthenticationChallenge:challenge];
}
- (BOOL)connection:(NSURLConnection *)connection canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)space
{
	return [_delegate download:self canAuthenticateAgainstProtectionSpace:space];
}

@end
