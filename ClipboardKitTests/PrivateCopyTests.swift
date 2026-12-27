import Testing

@testable import ClipboardKit

struct PrivateCopyTests
{
    @Test(arguments: ["482913", "482 913", "Tr0ub4dor&3", "hibfa7-qyxmeR-kibwof", "aB3dE5fG7hJ9kL"])
    func secretsAreRecognized(_ text: String)
    {
        #expect(PrivateCopy.looksLikeSecret(text))
    }

    @Test(arguments: ["2026", "Hello", "iPhone17ProMax", "Report-2026-Final.pdf", "https://example.com/A1b2?c=D3", "First.Last+1@example.com", "Meet at 10:30, Room B2"])
    func ordinaryTextIsKept(_ text: String)
    {
        #expect(!PrivateCopy.looksLikeSecret(text))
    }
}
