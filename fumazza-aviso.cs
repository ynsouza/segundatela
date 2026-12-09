// Aviso para a operadora, no monitor PRINCIPAL (o do PDV): "Café por conta do Fumazza - abata 1 café".
// Escrito em C# 5 para compilar no Windows PowerShell 5.1:
//   Add-Type -ReferencedAssemblies System.Drawing,System.Windows.Forms -TypeDefinition <este arquivo>
// A janela roda em uma thread própria (não depende do laço do programa), fica sempre na frente,
// NÃO rouba o foco do PDV e deixa o mouse passar (o clique vai para o PDV).
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Threading;
using System.Windows.Forms;

public static class AvisoCaixa
{
    static Thread fio;
    static AvisoForm janela;
    static readonly object trava = new object();
    static ManualResetEvent pronta = new ManualResetEvent(false);

    // Mostra (ou troca o texto de) o aviso. posicao: "topo" (padrão) ou "baixo".
    public static void Mostrar(string titulo, string texto, string rodape, string posicao)
    {
        lock (trava)
        {
            if (fio == null || !fio.IsAlive)
            {
                pronta.Reset();
                fio = new Thread(Corpo);
                fio.SetApartmentState(ApartmentState.STA);
                fio.IsBackground = true;          // fecha junto com o programa
                fio.Start();
                pronta.WaitOne(3000);
            }
            AvisoForm j = janela;
            if (j == null || !j.IsHandleCreated) return;
            try { j.BeginInvoke(new MethodInvoker(delegate { j.Exibir(titulo, texto, rodape, posicao); })); } catch (Exception) { }
        }
    }

    public static void Esconder()
    {
        lock (trava)
        {
            AvisoForm j = janela;
            if (j == null || !j.IsHandleCreated) return;
            try { j.BeginInvoke(new MethodInvoker(delegate { j.Ocultar(); })); } catch (Exception) { }
        }
    }

    static void Corpo()
    {
        try
        {
            AvisoForm j = new AvisoForm();
            janela = j;
            IntPtr h = j.Handle;                  // cria a janela (ainda escondida) nesta thread
            pronta.Set();
            Application.Run(new ApplicationContext());   // laço de mensagens sem janela principal: a janela só aparece em Exibir()
        }
        catch (Exception) { pronta.Set(); }
    }
}

class AvisoForm : Form
{
    string titulo = "", texto = "", rodape = "";
    bool piscaClara;
    System.Windows.Forms.Timer pisca = new System.Windows.Forms.Timer();

    public AvisoForm()
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        TopMost = true;
        BackColor = Color.FromArgb(47, 36, 32);
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);
        Opacity = 0.97;                           // janela "em camadas": permite o mouse passar
        pisca.Interval = 600;
        pisca.Tick += delegate { piscaClara = !piscaClara; Invalidate(); };
    }

    protected override bool ShowWithoutActivation { get { return true; } }

    // Application.Run(janela) tentaria mostrar a janela logo de cara: só aparece quando Exibir() mandar
    bool podeMostrar;
    protected override void SetVisibleCore(bool value)
    {
        base.SetVisibleCore(value && podeMostrar);
    }

    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams cp = base.CreateParams;
            // sem foco + fora da barra de tarefas + sempre na frente + transparente ao clique
            cp.ExStyle |= 0x08000000 | 0x00000080 | 0x00000008 | 0x00000020;
            return cp;
        }
    }

    public void Exibir(string t, string x, string r, string posicao)
    {
        titulo = t ?? ""; texto = x ?? ""; rodape = r ?? "";
        Rectangle area = Screen.PrimaryScreen.WorkingArea;
        int largura = Math.Min(area.Width - 40, Math.Max(520, area.Width * 46 / 100));
        int altura = Math.Max(150, area.Height * 20 / 100);
        int esq = area.Left + (area.Width - largura) / 2;
        int topo = (posicao == "baixo") ? area.Bottom - altura - 24 : area.Top + 20;
        SetBounds(esq, topo, largura, altura);
        podeMostrar = true;
        if (!Visible) { piscaClara = false; Show(); pisca.Start(); }
        TopMost = true;
        Invalidate();
    }

    public void Ocultar()
    {
        pisca.Stop();
        podeMostrar = false;
        if (Visible) Hide();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
        Color caramelo = Color.FromArgb(198, 169, 146), bege = Color.FromArgb(230, 227, 216), brasa = Color.FromArgb(238, 134, 43), cinza = Color.FromArgb(156, 148, 138);
        float u = Height / 150f;                  // unidade proporcional à altura da janela
        g.Clear(BackColor);
        using (Pen borda = new Pen(piscaClara ? bege : brasa, Math.Max(4f, 5f * u)))
        {
            g.DrawRectangle(borda, borda.Width / 2, borda.Width / 2, Width - borda.Width, Height - borda.Width);
        }
        float x = 26f * u;
        using (Font fe = new Font("Segoe UI Emoji", 40f * u, FontStyle.Regular, GraphicsUnit.Pixel))
        {
            g.DrawString("☕", fe, Brushes.White, x, Height / 2f - 30f * u);
        }
        x += 70f * u;
        float larg = Width - x - 20f * u;
        using (StringFormat sf = new StringFormat())
        {
            sf.Trimming = StringTrimming.EllipsisWord;
            using (Font ft = new Font("Segoe UI Semibold", 15f * u, FontStyle.Regular, GraphicsUnit.Pixel))
            using (SolidBrush bt = new SolidBrush(caramelo))
            {
                g.DrawString(titulo.ToUpper(), ft, bt, new RectangleF(x, 16f * u, larg, 24f * u), sf);
            }
            using (Font fx = new Font("Segoe UI", 28f * u, FontStyle.Bold, GraphicsUnit.Pixel))
            using (SolidBrush bx = new SolidBrush(bege))
            {
                g.DrawString(texto, fx, bx, new RectangleF(x, 44f * u, larg, 74f * u), sf);
            }
            if (rodape.Length > 0)
            {
                using (Font fr = new Font("Segoe UI", 14f * u, FontStyle.Regular, GraphicsUnit.Pixel))
                using (SolidBrush br = new SolidBrush(cinza))
                {
                    g.DrawString(rodape, fr, br, new RectangleF(x, Height - 34f * u, larg, 22f * u), sf);
                }
            }
        }
    }
}
