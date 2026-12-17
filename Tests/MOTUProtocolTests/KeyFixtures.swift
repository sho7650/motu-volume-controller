/// テスト専用に openssl で生成した使い捨て RSA-2048 公開鍵（秘密鍵は破棄済み）。
enum KeyFixtures {
    static let spkiPEM = """
        -----BEGIN PUBLIC KEY-----
        MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA6kGBkBJ8SSH/cypPnYmW
        c/P1bSNOlbzDrbNVb4MrWPTmmOfNLPmYHQB98tRuCkTMmCizuNUnW3wwEaDGqQd3
        DXtG+yiNBvDMBjrDJfR/dOUoZLGVQwirfUnmoSvJH4wFNmGug/FqZ8trTX5RDBgu
        VNKqxXbmcRhi2hyPaQJAsaR6E9hH418mKrictVmiCTdUvuPBVtmUGWB49v/ZtabS
        TD4nzXqRwzmADqf9GYRkVdfiTz63Y0gxoR525bXljdkuEmZdJ/ue6eMBVqil3QJw
        GHPCku8JrlZg1oNZtdOcVUeVzJ6r8vBr/CQVcZO9zxqRnGfqyMns/KC5G78sCeeZ
        mwIDAQAB
        -----END PUBLIC KEY-----
        """
    static let pkcs1Base64 = "MIIBCgKCAQEA6kGBkBJ8SSH/cypPnYmWc/P1bSNOlbzDrbNVb4MrWPTmmOfNLPmYHQB98tRuCkTMmCizuNUnW3wwEaDGqQd3DXtG+yiNBvDMBjrDJfR/dOUoZLGVQwirfUnmoSvJH4wFNmGug/FqZ8trTX5RDBguVNKqxXbmcRhi2hyPaQJAsaR6E9hH418mKrictVmiCTdUvuPBVtmUGWB49v/ZtabSTD4nzXqRwzmADqf9GYRkVdfiTz63Y0gxoR525bXljdkuEmZdJ/ue6eMBVqil3QJwGHPCku8JrlZg1oNZtdOcVUeVzJ6r8vBr/CQVcZO9zxqRnGfqyMns/KC5G78sCeeZmwIDAQAB"
}
