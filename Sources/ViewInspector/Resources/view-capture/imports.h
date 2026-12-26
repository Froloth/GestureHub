@import Foundation;
@import UIKit;
@import Darwin;
@interface NSObject (GHViewInspectorHierarchyRequest)
+ (id)sharedHub;
- (NSData *)performRequestWithRequestInBase64:(NSString *)request;
@end
