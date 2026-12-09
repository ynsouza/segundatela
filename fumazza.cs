// Desenho e impressão do cupom "Café por conta do Fumazza" (impressora térmica do caixa).
// Escrito em C# 5 para compilar no Windows PowerShell 5.1 (Add-Type -ReferencedAssemblies System.Drawing).
// As medidas são em centésimos de polegada (padrão da impressão do Windows): 100 = 1 polegada.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Printing;
using System.IO;
using System.Net.Sockets;

public class DadosCafe
{
    public string Loja = "PADARIA SILMAR";
    public string Titulo = "CAFÉ POR CONTA DO FUMAZZA";
    public string Item = "1 CAFÉ COADO PEQUENO";
    public string Texto = "";        // explicação, pode ter várias linhas (\n)
    public string Rodape = "";       // "Venda nº 1234 · 22/11/2026 14:35"
    public string Aviso = "";        // "Entregue este cupom ao caixa"
}

public static class CafeImpresso
{
    // Texto centralizado que quebra linha dentro da largura; devolve a altura usada.
    static float Escreve(Graphics g, string t, Font f, float y, float largura)
    {
        if (string.IsNullOrEmpty(t)) return 0;
        using (StringFormat sf = new StringFormat())
        {
            sf.Alignment = StringAlignment.Center;
            SizeF tam = g.MeasureString(t, f, (int)largura, sf);
            g.DrawString(t, f, Brushes.Black, new RectangleF(0, y, largura, tam.Height + 2), sf);
            return tam.Height;
        }
    }

    // Xícara com fumaça, em preto (a térmica só imprime preto). Ocupa uns 46 de altura a partir de y.
    static void Xicara(Graphics g, float cx, float y)
    {
        using (Pen vapor = new Pen(Color.Black, 2f))
        {
            vapor.StartCap = LineCap.Round;
            vapor.EndCap = LineCap.Round;
            for (int i = -1; i <= 1; i++)
            {
                float x = cx + i * 9;
                g.DrawBezier(vapor, x, y + 14, x - 4, y + 9, x + 4, y + 4, x, y);
            }
        }
        g.FillEllipse(Brushes.Black, cx - 27, y + 38, 54, 7);             // pires
        g.FillPie(Brushes.Black, cx - 19, y + 8, 38, 40, 0, 180);          // corpo da xícara (metade de baixo)
        g.FillRectangle(Brushes.Black, cx - 19, y + 26, 38, 2);
        using (Pen asa = new Pen(Color.Black, 3f))
            g.DrawArc(asa, cx + 12, y + 20, 15, 13, -90, 180);              // alça
    }

    // Desenha o cupom a partir de y = 0 e devolve a altura total usada.
    public static float Desenhar(Graphics g, float largura, DadosCafe d)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        float y = 6;

        using (Font f = new Font("Georgia", 15, FontStyle.Bold)) y += Escreve(g, d.Loja, f, y, largura) + 2;
        using (Pen p = new Pen(Color.Black, 1.5f)) g.DrawLine(p, largura * 0.15f, y, largura * 0.85f, y);
        y += 9;
        Xicara(g, largura / 2, y);
        y += 54;
        using (Font f = new Font("Arial", 11.5f, FontStyle.Bold)) y += Escreve(g, d.Titulo, f, y, largura) + 8;

        // caixa com o item
        using (Font f = new Font("Arial", 10.5f, FontStyle.Bold))
        {
            SizeF tam = g.MeasureString(d.Item, f, (int)(largura - 16));
            float bw = Math.Min(largura - 8, tam.Width + 20), bh = tam.Height + 10;
            float bx = (largura - bw) / 2;
            using (Pen p = new Pen(Color.Black, 2.5f)) g.DrawRectangle(p, bx, y, bw, bh);
            g.DrawString(d.Item, f, Brushes.Black, new RectangleF(bx, y + 5, bw, tam.Height + 2), new StringFormat { Alignment = StringAlignment.Center });
            y += bh + 10;
        }

        if (!string.IsNullOrEmpty(d.Texto))
            using (Font f = new Font("Arial", 9f)) y += Escreve(g, d.Texto, f, y, largura) + 6;

        using (Pen p = new Pen(Color.Black, 1f)) { p.DashStyle = DashStyle.Dash; g.DrawLine(p, 6, y, largura - 6, y); }
        y += 5;
        using (Font f = new Font("Arial", 7.5f)) y += Escreve(g, d.Rodape, f, y, largura) + 1;
        using (Font f = new Font("Arial", 8.5f, FontStyle.Bold)) y += Escreve(g, d.Aviso, f, y, largura);
        return y + 40;   // folga para o corte
    }

    // Manda para a impressora. impressora vazia = padrão do Windows. larguraMm = área útil do papel.
    public static void Imprimir(string impressora, float larguraMm, float alturaMm, DadosCafe d)
    {
        PrintDocument pd = new PrintDocument();
        if (!string.IsNullOrEmpty(impressora)) pd.PrinterSettings.PrinterName = impressora;
        if (!pd.PrinterSettings.IsValid) throw new InvalidOperationException("Impressora não encontrada: " + impressora);
        pd.DocumentName = "Café Fumazza";
        float largura = larguraMm / 25.4f * 100f;
        if (alturaMm > 0)
        {
            try { pd.DefaultPageSettings.PaperSize = new PaperSize("Cafe", (int)Math.Round(largura + 20), (int)Math.Round(alturaMm / 25.4f * 100f)); }
            catch (Exception) { }
        }
        pd.PrintPage += delegate(object sender, PrintPageEventArgs e)
        {
            float util = largura;
            RectangleF area = e.PageSettings.PrintableArea;
            if (area.Width > 50 && area.Width < util) util = area.Width;
            Desenhar(e.Graphics, util, d);
            e.HasMorePages = false;
        };
        pd.Print();
    }

    // ---------- impressão direta pela rede (térmica ESC/POS, porta 9100), sem instalar a impressora no Windows ----------
    // pontosLargura = pontos úteis por linha (80 mm = 576; 58 mm = 384; impressoras de 203 dpi).
    // Devolve os bytes ESC/POS: iniciar, imagem do cupom (raster em faixas), avanço do papel e corte (opcional).
    public static byte[] MontarEscPos(DadosCafe d, int pontosLargura, bool cortar)
    {
        if (pontosLargura < 8) pontosLargura = 576;
        pontosLargura = (pontosLargura / 8) * 8;                  // o raster é em bytes de 8 pontos
        const float escala = 2.03f;                               // 203 dpi / 100 (o desenho usa centésimos de polegada)
        const int alturaMax = 3000;
        float largura = pontosLargura / escala;
        int altura;
        bool[] preto;
        using (Bitmap bmp = new Bitmap(pontosLargura, alturaMax, PixelFormat.Format24bppRgb))
        {
            bmp.SetResolution(100f, 100f);                        // 1 unidade = 1/100 pol.: as fontes ficam do tamanho do papel
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.Clear(Color.White);
                g.ScaleTransform(escala, escala);
                float usado = Desenhar(g, largura, d);
                altura = (int)Math.Ceiling(usado * escala);
            }
            if (altura < 16) altura = 16;
            if (altura > alturaMax) altura = alturaMax;
            preto = new bool[pontosLargura * altura];
            BitmapData bd = bmp.LockBits(new Rectangle(0, 0, pontosLargura, altura), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
            try
            {
                byte[] linha = new byte[bd.Stride];
                for (int y = 0; y < altura; y++)
                {
                    System.Runtime.InteropServices.Marshal.Copy(new IntPtr(bd.Scan0.ToInt64() + (long)y * bd.Stride), linha, 0, bd.Stride);
                    for (int x = 0; x < pontosLargura; x++)
                    {
                        int i = x * 3;                           // B, G, R
                        int lum = (linha[i] * 29 + linha[i + 1] * 150 + linha[i + 2] * 77) >> 8;
                        preto[y * pontosLargura + x] = lum < 150;
                    }
                }
            }
            finally { bmp.UnlockBits(bd); }
        }

        int bytesLinha = pontosLargura / 8;
        MemoryStream ms = new MemoryStream();
        ms.WriteByte(0x1B); ms.WriteByte(0x40);                   // ESC @  (iniciar)
        const int faixa = 128;                                    // linhas por comando: aceito por qualquer modelo
        for (int y0 = 0; y0 < altura; y0 += faixa)
        {
            int h = Math.Min(faixa, altura - y0);
            ms.WriteByte(0x1D); ms.WriteByte(0x76); ms.WriteByte(0x30); ms.WriteByte(0x00);   // GS v 0 (imagem raster)
            ms.WriteByte((byte)(bytesLinha & 0xFF)); ms.WriteByte((byte)(bytesLinha >> 8));
            ms.WriteByte((byte)(h & 0xFF)); ms.WriteByte((byte)(h >> 8));
            for (int y = y0; y < y0 + h; y++)
                for (int bx = 0; bx < bytesLinha; bx++)
                {
                    int v = 0;
                    for (int bit = 0; bit < 8; bit++)
                        if (preto[y * pontosLargura + bx * 8 + bit]) v |= 0x80 >> bit;
                    ms.WriteByte((byte)v);
                }
        }
        ms.WriteByte(0x1B); ms.WriteByte(0x64); ms.WriteByte(cortar ? (byte)4 : (byte)6);      // ESC d n (avança o papel)
        if (cortar) { ms.WriteByte(0x1D); ms.WriteByte(0x56); ms.WriteByte(0x42); ms.WriteByte(0x00); }   // GS V 66 0 (corte parcial)
        return ms.ToArray();
    }

    // Manda o cupom direto para a impressora pelo IP. Lança exceção com mensagem clara se não conseguir.
    public static void ImprimirPorIp(string ip, int porta, int pontosLargura, bool cortar, DadosCafe d)
    {
        if (string.IsNullOrEmpty(ip)) throw new InvalidOperationException("IP da impressora vazio.");
        if (porta < 1 || porta > 65535) porta = 9100;
        byte[] dados = MontarEscPos(d, pontosLargura, cortar);
        TcpClient cli = new TcpClient();
        try
        {
            IAsyncResult ar = cli.BeginConnect(ip, porta, null, null);
            if (!ar.AsyncWaitHandle.WaitOne(5000)) throw new InvalidOperationException("A impressora " + ip + ":" + porta + " não respondeu em 5 segundos (confira o IP, a rede e se está ligada).");
            try { cli.EndConnect(ar); }
            catch (SocketException e) { throw new InvalidOperationException("Não consegui conectar na impressora " + ip + ":" + porta + " (" + e.Message + ")."); }
            cli.SendTimeout = 8000;
            cli.LingerState = new LingerOption(true, 5);          // não fecha antes de a impressora receber tudo
            NetworkStream ns = cli.GetStream();
            ns.WriteTimeout = 8000;
            ns.Write(dados, 0, dados.Length);
            ns.Flush();
            cli.Client.Shutdown(SocketShutdown.Send);
        }
        finally { cli.Close(); }
    }
}
