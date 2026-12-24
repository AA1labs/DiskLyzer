import Testing
@testable import DiskEngine

@Test(arguments: Category.allCases)
func everyRuleSaysWhyAndWhatRemovingItDoes(category: Category) {
    #expect(!category.label.isEmpty && !category.reason.isEmpty && !category.remedy.isEmpty)
}
