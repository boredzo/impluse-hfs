//
//  TestCatalogBuilder.m
//  UnitTests
//

#import <XCTest/XCTest.h>

#import <hfs/hfs_format.h>

#import "ImpCatalogBuilder.h"
#import "ImpMutableBTreeFile.h"
#import "ImpBTreeNode.h"
#import "ImpTextEncodingConverter.h"

/*!Tests for ImpCatalogBuilder.
 *
 *NOTE: In the UnitTests target, ImpCatalogBuilder.m is compiled with NS_BLOCK_ASSERTIONS defined (see its per-file compiler flags), so that these tests exercise the same code paths as a Release build of impluse. This matters because a bug that only manifests when assertions are compiled out (such as an assertion with a side effect) would otherwise pass in a Debug test run.
 */
@interface TestCatalogBuilder : XCTestCase

@end

@implementation TestCatalogBuilder

///Enough files to span many leaf nodes, so that the builder has to start a new node many times over.
enum { numberOfFilesToCreate = 500 };
static HFSCatalogNodeID const testParentFolderID = kHFSFirstUserCatalogNodeID;

- (NSString *_Nonnull) nameOfFileNumber:(NSUInteger const)fileIdx {
	//Long-ish names make for big keys, which means fewer records per node and more node boundaries.
	return [NSString stringWithFormat:@"Test file number %04lu with a fairly long name", (unsigned long)fileIdx];
}

- (ImpMutableBTreeFile *_Nonnull) buildCatalogTreeWithNumberOfFiles:(NSUInteger const)numFiles {
	u_int16_t const nodeSize = [ImpBTreeFile nodeSizeForVersion:ImpBTreeVersionHFSPlusCatalog];
	ImpCatalogBuilder *_Nonnull const catBuilder = [[ImpCatalogBuilder alloc] initWithBTreeVersion:ImpBTreeVersionHFSPlusCatalog
		bytesPerNode:nodeSize
		expectedNumberOfItems:numFiles];
	for (NSUInteger fileIdx = 0; fileIdx < numFiles; ++fileIdx) {
		[catBuilder createFileInParent:testParentFolderID
			name:[self nameOfFileNumber:fileIdx]
			type:'TEXT'
			creator:'ttxt'
			finderFlags:0];
	}

	ImpMutableBTreeFile *_Nonnull const tree = [[ImpMutableBTreeFile alloc] initWithVersion:ImpBTreeVersionHFSPlusCatalog
		bytesPerNode:nodeSize
		nodeCount:catBuilder.totalNodeCount];
	[catBuilder populateTree:tree];
	return tree;
}

///Every file and thread record added to the builder must end up in the tree's leaf row. Regression test for records being dropped at leaf-node boundaries when assertions are disabled.
- (void) testAllRecordsArePresentInLeafNodes {
	ImpMutableBTreeFile *_Nonnull const tree = [self buildCatalogTreeWithNumberOfFiles:numberOfFilesToCreate];

	__block NSUInteger numLeafNodes = 0;
	__block NSUInteger numLeafRecords = 0;
	[tree walkLeafNodes:^bool(ImpBTreeNode *_Nonnull const node) {
		++numLeafNodes;
		numLeafRecords += node.numberOfRecords;
		return true;
	}];

	XCTAssertGreaterThan(numLeafNodes, 2, @"Test is not meaningful unless the records span multiple leaf nodes");
	//Each file has a file record and a file thread record.
	XCTAssertEqual(numLeafRecords, (NSUInteger)(numberOfFilesToCreate * 2), @"Catalog builder dropped %ld records across %lu leaf nodes", (long)(numberOfFilesToCreate * 2) - (long)numLeafRecords, (unsigned long)numLeafNodes);
}

///Every file added to the builder must be findable by searching the populated tree.
- (void) testAllFilesCanBeFoundBySearching {
	ImpMutableBTreeFile *_Nonnull const tree = [self buildCatalogTreeWithNumberOfFiles:numberOfFilesToCreate];
	ImpTextEncodingConverter *_Nonnull const tec = [[ImpTextEncodingConverter alloc] initWithHFSTextEncoding:kTextEncodingMacRoman];

	NSMutableArray <NSString *> *_Nonnull const missingNames = [NSMutableArray array];
	for (NSUInteger fileIdx = 0; fileIdx < numberOfFilesToCreate; ++fileIdx) {
		NSString *_Nonnull const name = [self nameOfFileNumber:fileIdx];
		struct HFSUniStr255 unicodeName;
		XCTAssertTrue([tec convertString:name toHFSUniStr255:&unicodeName]);

		ImpBTreeCursor *_Nullable const cursor = [tree searchCatalogTreeForItemWithParentID:CFSwapInt32HostToBig(testParentFolderID) unicodeName:&unicodeName];
		if (cursor == nil) {
			[missingNames addObject:name];
		}
	}

	XCTAssertEqual(missingNames.count, (NSUInteger)0, @"Could not find %lu files in the populated catalog: %@", (unsigned long)missingNames.count, missingNames);
}

@end
