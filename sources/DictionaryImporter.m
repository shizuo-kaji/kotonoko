//	DictionaryImporter.m
//	kotonoko
//

#import "DictionaryImporter.h"

NSString* const DictionaryImporterErrorDomain = @"jp.afternooncafe.kotonoko.importer";

@implementation DictionaryImporter

+(NSArray<Class>*) importerClasses
{
	static NSArray* classes = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSMutableArray* array = [NSMutableArray array];
		// 判定の確実なものから順に並べる
		for (NSString* name in @[@"StarDictImporter", @"MDictImporter", @"YomitanImporter",
								 @"PDICImporter", @"EijiroTextImporter", @"PDICLineTextImporter"]) {
			Class c = NSClassFromString(name);
			if (c && [c isSubclassOfClass:[DictionaryImporter class]]) [array addObject:c];
		}
		classes = [array copy];
	});
	return classes;
}


+(nullable Class) importerClassForPath:(NSString*)path
{
	for (Class c in [self importerClasses]) {
		@try {
			if ([c canImportPath:path]) return c;
		} @catch (NSException* e) {
			NSLog(@"[importer] %@ canImportPath failed: %@", c, e);
		}
	}
	return Nil;
}


+(BOOL) canImportPath:(NSString*)path { return NO; }

+(NSString*) titleForPath:(NSString*)path
{
	return [[path lastPathComponent] stringByDeletingPathExtension];
}

+(NSString*) formatName { return @""; }

-(BOOL) importPath:(NSString*)path
		  intoSink:(id<DictionaryEntrySink>)sink
		  progress:(void (^)(double))progress
			 error:(NSError**)error
{
	if (error) *error = [[self class] errorWithDescription:@"not implemented"];
	return NO;
}


+(NSError*) errorWithDescription:(NSString*)description
{
	return [NSError errorWithDomain:DictionaryImporterErrorDomain code:1
						   userInfo:@{NSLocalizedDescriptionKey: description ?: @""}];
}

@end
