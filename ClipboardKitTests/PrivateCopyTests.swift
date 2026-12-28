import Testing

@testable import ClipboardKit

struct PrivateCopyTests
{
    @Test(arguments: ["482913", "482 913", "Tr0ub4dor&3", "hibfa7-qyxmeR-kibwof", "aB3dE5fG7hJ9kL", "G-482913", "Lk7RwqPz2mXe", "Orbit-River-Maple-Candle7", "Candle482!",
                      "4111 1111 1111 1111", "378282246310005", "-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----"])
    func secretsAreRecognized(_ text: String)
    {
        #expect(PrivateCopy.looksLikeSecret(text))
    }

    @Test(arguments: ["2026", "Hello", "iPhone17ProMax", "Report-2026-Final.pdf", "https://example.com/A1b2?c=D3", "First.Last+1@example.com", "Meet at 10:30, Room B2", "05401", "250000", "20261227", "Q4-2026-Budget", "MacBookPro18,3",
                      "550e8400-e29b-41d4-a716-446655440000", "feature/ABC-123-fix", "#MondayMotivation2026",
                      "4111 1111 1111 1112", "-----BEGIN PUBLIC KEY-----"])
    func ordinaryTextIsKept(_ text: String)
    {
        #expect(!PrivateCopy.looksLikeSecret(text))
    }
}
